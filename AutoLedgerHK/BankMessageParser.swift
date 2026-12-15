import Foundation
import CryptoKit

// MARK: - 解析結果

/// 一筆成功解析嘅交易。金額以 minor units（例如港幣「分」）儲存，避免浮點誤差。
struct ParsedTransaction: Equatable {
    var amountMinor: Int
    var currencyCode: String
    var direction: TransactionDirection
    var merchant: String
    var category: ExpenseCategory
    var cardLast4: String?
    var needsReview: Bool
    var reviewReasons: [String]
    var fingerprint: String
    /// 轉賬來源戶口（空 = 匯入嗰陣先推斷）。八達通增值固定「信用卡」，
    /// 唔好俾 inferAccountName 因為訊息有「八達通」而推斷錯來源。
    var accountName: String = ""
    /// 轉賬目的地戶口（空 = 未指定）。八達通增值固定「八達通」。
    var destinationAccount: String = ""
    /// Round16：訊息同時寫明折合港幣（「JPY 12,800，折合 HKD 665.60」）
    /// 嗰陣嘅實際港幣金額（minor，0 = 冇）。入帳後存做 hkdMinor，
    /// 統計用實際扣賬港幣，唔用估計匯率重算。
    var hkdMinor: Int = 0
}

enum BankMessageParseResult: Equatable {
    case transaction(ParsedTransaction)
    /// 訊息唔係交易（例如驗證碼、推廣、純結餘通知），唔入帳。
    case ignored(reason: String)
}

/// Round7：忽略原因分類。捷徑「記錄交易」同時收到通知文字＋金額欄位嗰陣，
/// 只有 noAmount（內文冇金額、要用金額欄位兜底）先可以 fallback；
/// OTP／推廣／失敗／釣魚／結餘／空訊息係 hard ignore，金額欄位唔可以
/// 將佢哋救返入帳（以前 amount 有值就照 fallback，OTP 都入到帳）。
enum BankMessageIgnoreKind: Equatable {
    case empty
    case otp
    case promo
    case failedOrDue
    case phishing
    case noAmount
    case balanceOnly
    /// Round10：超長貼上（成段聊天紀錄／成份結單貼入嚟）——唔解析，
    /// 唔好喺幾萬字入面亂揀一個金額入帳，亦唔俾金額欄位 fallback 救返。
    case tooLong

    var blocksAmountFallback: Bool { self != .noAmount }
}

// MARK: - Parser

/// 純 Swift / Foundation 嘅銀行訊息 parser，方便單元測試同日後按銀行格式微調。
///
/// 設計原則：
/// - 寧願標記「待確認」，都唔好靜靜雞入錯數。
/// - 金額一定要有貨幣標記（HKD / HK$ / $ / 港幣 / USD …），避免捉到卡號、熱線電話、日期。
/// - 同一條訊息同時有交易金額同結餘時，優先揀交易關鍵字附近嘅金額。
enum BankMessageParser {

    static let unknownMerchant = "未知商戶"

    // MARK: 主入口

    static func parse(_ rawMessage: String) -> BankMessageParseResult {
        parseDetailed(rawMessage).result
    }

    /// 同 parse() 一樣，但忽略嗰陣附帶分類，俾捷徑 fallback 判斷用。
    static func parseDetailed(_ rawMessage: String)
        -> (result: BankMessageParseResult, ignoreKind: BankMessageIgnoreKind?) {
        // Round10：銀行訊息正常幾百字；超過 20,000 字多數係貼錯成段
        // 聊天紀錄／結單，解析會慢（主線程逐組關鍵字掃）又易揀錯金額，
        // 直接忽略並講明，俾用戶貼返單一條訊息。
        guard rawMessage.count <= 20_000 else {
            return (.ignored(reason: AppLanguage.text(
                "訊息太長，請只貼一條銀行／付款訊息",
                "Message too long — please paste a single bank / payment message")), .tooLong)
        }
        // 全形英數字／標點（ＨＫＤ ６８．００）先正規化做半形，
        // 唔好因為輸入法全形就搵唔到金額。￥（U+FFE5）唔喺範圍內，保留。
        // Round65：簡體中文（內地銀行／支付寶／微信支付訊息）一併
        // 正規化做繁體香港用詞，之後成個 parser 嘅繁體關鍵字表先
        // 認到「转账／账户余额／验证码／先买后付」呢啲寫法。
        let trimmedMessage = normalizingSimplifiedChinese(
                normalizingFullWidth(rawMessage))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMessage.isEmpty else {
            return (.ignored(reason: AppLanguage.text("訊息係空嘅", "The message is empty")), .empty)
        }
        // 先刪走 footer 行／footer 部分（例如「切勿向任何人透露」），
        // 等真交易唔會因為 footer 字眼成條被忽略；刪剩嘅先再判斷係咪 OTP。
        let message = strippingFooter(trimmedMessage)
        if message.isEmpty {
            if containsAny(trimmedMessage.lowercased(), otpKeywords) {
                return (.ignored(reason: AppLanguage.text("似係驗證碼訊息，已忽略", "Looks like a verification code message — ignored")), .otp)
            }
            return (.ignored(reason: AppLanguage.text("訊息係空嘅", "The message is empty")), .empty)
        }
        let lower = message.lowercased()

        // 1. 驗證碼 / OTP：只喺同時滿足以下三點先忽略，唔入帳、唔儲存內容去分析。
        // (a) 有驗證碼字眼；(b) 有 4-8 位獨立數字碼；(c) 完全冇交易關鍵字。
        // 有交易關鍵字＋金額嘅一律當交易解析，唔會因為 footer 殘留字眼而消失。
        let hasTransactionKeywordForOTP = containsAny(lower, expenseKeywords + incomeKeywords)
        if containsAny(lower, otpKeywords), containsStandaloneCode(message), !hasTransactionKeywordForOTP {
            return (.ignored(reason: AppLanguage.text("似係驗證碼訊息，已忽略", "Looks like a verification code message — ignored")), .otp)
        }
        // OTP 授權訊息：「驗證碼 123456，你正在付款 HKD 500」／
        // "OTP 654321 to authorize payment of HKD 1,200" 係叫你確認一筆
        // 未完成嘅付款，唔係已入帳交易；有明確完成字眼先照常解析。
        if containsAny(lower, otpKeywords), containsStandaloneCode(message),
           containsAny(lower, otpAuthorizationKeywords),
           !containsAny(lower, explicitCompletedTransactionKeywords) {
            return (.ignored(reason: AppLanguage.text("似係驗證碼授權訊息，未有實際交易，已忽略", "Looks like an OTP authorization message — ignored")), .otp)
        }

        let hasTransactionKeyword = hasTransactionKeywordForOTP

        // Round65 P0：錢未郁／未完成授權／指示設定／額度批核，
        // 唔係交易，成條 hard ignore（金額欄位 fallback 都唔可以
        // 救返）。四類都要排喺推廣／明確完成豁免之前判：例如
        // BNPL「application was approved」入面嘅 approved 係批核
        // 唔係付款完成，唔可以俾 explicitCompleted 嗰表放行；
        // 每類自己認真正完成字眼（付款成功／已扣賬／已入賬／
        // 還款成功…）先放行俾下面照常解析，completed control
        // 唔會俾吞。
        // (a) 付款請求／待收款：對方請求你俾錢、或者筆錢仲待
        // 收／待入賬／待兌現，收到／俾咗嗰陣會有完成訊息。
        if isPaymentRequestOrPendingReceiptNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係付款請求／待收款通知，未有實際交易，已忽略", "Looks like a payment request / pending receipt notice — ignored")), .failedOrDue)
        }
        // (b) 雙向短訊授權：叫你回覆 Y／是／1 確認交易，係等緊
        // 授權，未授權就未扣賬；同 OTP 授權一樣歸 otp hard ignore。
        if isTwoWaySMSAuthorisationNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係雙向短訊授權訊息，未有實際交易，已忽略", "Looks like a two-way SMS authorisation message — ignored")), .otp)
        }
        // (c) eDDA／常行指示設立／更改／取消：訊息入面嘅金額
        // 通常係每月上限，唔係扣咗嘅錢；真扣賬完成訊息照入。
        if isDirectDebitInstructionLifecycleNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係 eDDA／常行指示設立或取消通知，未有實際交易，已忽略", "Looks like an eDDA / standing instruction setup or cancellation notice — ignored")), .failedOrDue)
        }
        // (d) BNPL（先買後付）批核：批咗額度唔係消費，之後真
        // 付款／分期還款完成訊息先入帳，唔好同批核額雙重計算。
        if isBNPLApprovalNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係先買後付批核通知，未有實際交易，已忽略", "Looks like a buy-now-pay-later approval notice — ignored")), .failedOrDue)
        }
        // Round66 (e) 交易生命週期：預授權作廢（void）／凍結
        // 解除（hold released）係未結算授權取消，錢冇郁過，
        // 同預授權本身一樣忽略，唔好當收入同原支出抵銷（原
        // 預授權根本冇入帳）；沖正／拒付／退款／兌現處理中
        // 錢未返到，一樣忽略。真正完成嘅沖正／拒付入賬／
        // 部分退款照入收入（抵銷原支出）、拒付撤銷重新扣賬
        // 照入支出、解除凍結後正式簽賬照入支出，守衛自己
        // 認完成字眼放行，completed control 唔會俾吞。
        if isTransactionLifecycleNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係交易作廢／凍結解除／處理中通知，未有實際交易，已忽略", "Looks like a void / hold-release / pending lifecycle notice — ignored")), .failedOrDue)
        }
        // Overnight round41 (f) 旅遊／網購／訂閱／退款爭議
        // 生命週期：行程提醒、入住先收費、訂單發貨簽收、
        // 出價、訂閱續期試用提醒同取消、退款處理中／被拒、
        // 爭議申請調查中，錢未郁或者一早郁咗（發貨簽收係
        // 已付款訂單嘅物流狀態），以前當支出／收入靜默入帳，
        // 真扣賬／真退款嗰陣雙重計算。守衛自己認完成字眼
        // 放行，completed control 唔會俾吞。
        if isCommerceLifecycleNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係行程／訂單／訂閱／退款爭議狀態通知，未有實際交易，已忽略", "Looks like a travel / order / subscription / refund-dispute status notice — ignored")), .failedOrDue)
        }
        // Overnight round49 (g) 銀行／虛擬銀行／電子錢包
        // 未郁錢通知：支票待兌現／轉賬匯款處理中待核實、
        // 貸款分期批核未存入、額度上限調整、收費利率
        // 調整預告、外幣匯率報價、可疑交易封卡、交易
        // 被拒、預定轉賬未執行、純結餘夾設定金額。
        // 以前當收入／支出／轉賬靜默入帳，真郁錢嗰陣
        // 雙重計算（匯率報價仲拎 7.80 當 HKD 7.80）。
        // 守衛自己認完成字眼放行，completed control
        // （批核後已存入、待兌現後已入賬、預定轉賬已
        // 執行、分期首期已扣賬）唔會俾吞。
        if isBankFintechNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係銀行／電子錢包狀態通知，未有實際交易，已忽略", "Looks like a bank / e-wallet status notice — ignored")), .failedOrDue)
        }
        // Overnight round57 (h) 政府公共／醫療／教育／物業
        // 租金／強積金薪酬未郁錢通知：津貼資格可獲未申請、
        // 消費券將獲發將派發、補貼可領取未領、寬減上限
        // 將抵扣、課程招生月費、租金將調整、按金佣金報價
        // 式金額、報銷索償審核中、獎學金將發放、醫療券
        // 制度金額、學費分期截止日。以前當收入／支出靜默
        // 入帳，真郁錢嗰陣雙重計算。守衛自己認完成字眼
        // 放行，completed control（批核後已存入、索償已
        // 賠付、租金調整後已繳付）唔會俾吞。
        if isPublicServiceNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係政府／醫療／教育／物業狀態通知，未有實際交易，已忽略", "Looks like a public-service / medical / education / property status notice — ignored")), .failedOrDue)
        }
        // Overnight round65 (i) 投資／平台收入／慈善／汽車／
        // 寵物家居未郁錢通知：新股認購截止入場費、買賣訂單
        // 取消／處理中、收益預估、捐款退稅證明、月捐將開始
        // 扣除、隧道費月結單到期、預約確認到場先俾。以前當
        // 支出／收入／轉賬靜默入帳，真郁錢嗰陣雙重計算。
        // 守衛自己認完成字眼放行，control 唔會俾吞。
        if isGigCharityCarHomeNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係投資／平台／慈善／汽車／家居狀態通知，未有實際交易，已忽略", "Looks like an investment / platform / charity / car / home status notice — ignored")), .failedOrDue)
        }
        // Overnight round73 (j) 飲食零售／美容健身娛樂／跨境
        // 匯款／小生意／儲值會籍未郁錢通知：菜單價目、訂座
        // 提醒人均消費、排隊叫號預計消費、門票即將開售票價、
        // 匯款申請待審批、客戶承諾付款未收到、套票剩餘堂數
        // 價值。以前當支出／轉賬靜默入帳，真俾錢／真匯出／
        // 真收款嗰陣雙重計算。守衛自己認完成字眼放行，
        // completed control（訂座按金已扣除夾提醒、月費已
        // 扣除夾下月將扣除、儲值卡充值成功夾積分到期）唔吞。
        if isDiningRetailBusinessNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係餐飲零售／娛樂／匯款／生意狀態通知，未有實際交易，已忽略", "Looks like a dining / retail / entertainment / remittance / business status notice — ignored")), .failedOrDue)
        }
        // Overnight round81 (k) 分期貸款／積分里數／家庭照顧／
        // 牌照罰款法律未郁錢通知：開戶獎賞高達夾存入維持條件、
        // 院舍月費將調整下月生效、積分兌換實付零元（冇現金郁，
        // 兌換價值唔係支出）、按揭放款存入賣方律師戶口（跟
        // round23 放款設計，唔係收入亦唔係日常支出）。以前當
        // 收入／支出靜默入帳，真入賬／真繳費嗰陣雙重計算。
        // 守衛自己認完成字眼放行，control（還款成功夾積分到期、
        // 回贈已存入夾積分結餘、罰款已繳付夾逾期附加費）唔吞。
        if isLoanPointsFamilyLegalNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係貸款／積分／家庭照顧／牌照法律狀態通知，未有實際交易，已忽略", "Looks like a loan / points / family-care / licence-legal status notice — ignored")), .failedOrDue)
        }
        // Overnight round89 (l) 公用事業電訊／交通／政府學校／
        // 醫療保險索償／退款爭議／跨境錢包／薪酬強積金未郁錢
        // 通知：保險公司直接向醫院付款（用戶毋須付款）、保費
        // 假期毋須繳付、退款申請已提出等商戶回覆、電費車費
        // 將於下月調整、爭議款項調查進行中未有暫時存入、薪金
        // 上調下期生效。以前當支出／收入／轉賬靜默入帳，真
        // 郁錢嗰陣雙重計算。守衛自己認完成字眼放行，control
        // （電費已繳付夾下期預計、索償已存入夾保單到期、退款
        // 已退回夾爭議結案、薪金已入賬夾強積金結餘）唔吞。
        if isUtilityTransportClaimNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係公用事業／交通／保險索償／退款爭議／薪酬狀態通知，未有實際交易，已忽略", "Looks like a utility / transport / insurance-claim / refund-dispute / salary status notice — ignored")), .failedOrDue)
        }
        // Overnight round97 (m) 物業／串流遊戲／慈善／匯款
        // 外匯／證券股息／補習／寵物／旅遊未郁錢通知：物業
        // 估價報告估值（唔係交易，估價費已付款照入）、租約
        // 續期邀請新租金請回覆（未簽未俾，租金已扣除夾邀請
        // 照入）、疫苗檢查提醒請預約費用約（未做未俾，疫苗
        // 已付款夾提醒照入）。以前當轉賬／支出靜默入帳，真
        // 俾錢嗰陣雙重計算。守衛自己認完成字眼放行。
        if isPropertyPetTravelNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係物業估價／續租邀請／寵物醫療提醒通知，未有實際交易，已忽略", "Looks like a property valuation / lease renewal / pet-care reminder notice — ignored")), .failedOrDue)
        }

        // 2. 推廣／廣告訊息（v4.1.8 加強）：有推廣訊號（禮遇／優惠期／價值高達／
        // 條款及細則／親臨門市／數量有限／送完即止／查詢…取消 footer／短連結等）
        // 而且冇強交易字眼（付款成功／已扣賬／簽賬／交易成功／入賬…），成條忽略，
        // 唔入待確認。強交易字眼贏推廣字眼：真收據寫住「優惠」照常入帳。
        // 推廣訊號夠多（>=2 組）嗰陣，泛稱「簽賬／扣賬／入賬」唔算數：
        // Mox 推廣寫「用 Mox Card 簽賬」係叫你去簽，唔係已經簽咗。
        // 要有明確完成字眼（付款成功／已扣賬／交易成功…）先贏到推廣。
        // Round21：商業登記費／廣告費／推廣費係自由工作開支簡寫，
        // 入面嘅「登記／廣告／推廣」唔係推廣訊號；推廣訊號少過
        // 兩組嗰陣唔好成條吞咗（真推廣文案通常多組訊號）。
        if isPromoMessage(lower),
           !containsAny(lower, explicitCompletedTransactionKeywords),
           !isGigExpenseShorthand(lower),
           // Round25：婚姻登記費／結婚註冊費簡寫入面嘅「登記」
           // 係開支名本身，唔係推廣文案；推廣訊號少過兩組先
           // 豁免，婚展優惠（多組訊號）照忽略。
           !isWeddingShorthand(lower),
           // Round26：出生登記費／出世紙簡寫入面嘅「登記」
           // 係開支名本身，唔係推廣文案；推廣訊號少過兩組先
           // 豁免，嬰兒用品優惠（多組訊號）照忽略。
           !isBabyShorthand(lower),
           // Round31：慈善捐款簡寫入面嘅「立即／參加」可能係
           // 月捐登記確認，推廣訊號少過兩組先豁免，勸捐推廣
           // （多組訊號）照忽略。
           !isCharityShorthand(lower),
           // Round32：廣告收益簡寫入面嘅「廣告」係收入名
           // 本身，唔係推廣文案；推廣訊號少過兩組先豁免。
           !isSideHustleShorthand(lower),
           // Round33：租約登記費簡寫入面嘅「登記」係開支名
           // 本身，唔係推廣文案；推廣訊號少過兩組先豁免。
           !isMovingShorthand(lower),
           // Round34：移民申請費簡寫入面嘅「申請」係開支名
           // 本身，唔係推廣文案；推廣訊號少過兩組先豁免。
           !isImmigrationShorthand(lower),
           // Round35：社區照顧券／院舍申請簡寫入面嘅「申請」
           // 係開支名本身，唔係推廣文案；推廣訊號少過兩組
           // 先豁免，長者優惠推廣（多組訊號）照忽略。
           !isElderlyCareShorthand(lower),
           // Round36：外傭簽證申請／僱傭中心登記簡寫入面
           // 嘅「申請／登記」係開支名本身，唔係推廣文案；
           // 推廣訊號少過兩組先豁免，中介優惠推廣（多組
           // 訊號）照忽略。
           !isDomesticHelperShorthand(lower),
           // Round37：入學申請費／學校債券登記費／朗誦節
           // 參加費簡寫入面嘅「申請／登記／參加」係開支名
           // 本身，唔係推廣文案；推廣訊號少過兩組先豁免，
           // 補習社優惠推廣（多組訊號）照忽略。
           !isSchoolShorthand(lower),
           // Round38：死亡登記費／龕位申請費簡寫入面嘅
           // 「登記／申請」係開支名本身，唔係推廣文案；
           // 推廣訊號少過兩組先豁免，殯儀優惠推廣（多組
           // 訊號）照忽略。
           !isFuneralShorthand(lower),
           // Round39：法律援助申請／法庭登記簡寫入面嘅
           // 「申請／登記」係開支名本身，唔係推廣文案；
           // 推廣訊號少過兩組先豁免，律師優惠推廣照忽略。
           !isLegalShorthand(lower),
           // Round40：投保申請費／保險登記費簡寫入面嘅
           // 「申請／登記」係開支名本身，唔係推廣文案；
           // 推廣訊號少過兩組先豁免，保險優惠推廣照忽略。
           !isInsuranceShorthand(lower),
           // Round41：健身登記費／馬拉松報名參加簡寫入面
           // 嘅「登記／參加／報名」係開支名本身，唔係推廣
           // 文案；推廣訊號少過兩組先豁免，健身優惠推廣照
           // 忽略。
           !isFitnessShorthand(lower),
           // Round42：工作坊登記／興趣堂報名／營地申請簡
           // 寫入面嘅「登記／報名／申請」係開支名本身，
           // 唔係推廣文案；推廣訊號少過兩組先豁免，興趣
           // 優惠推廣照忽略。
           !isHobbyShorthand(lower),
           // Round43：餐廳登記／訂枱參加簡寫入面嘅「登
           // 記／參加／訂枱」係開支名本身，唔係推廣文
           // 案；推廣訊號少過兩組先豁免，餐飲優惠推廣照
           // 忽略。
           !isDiningShorthand(lower),
           // Round44：超市會員登記／街市參加簡寫入面嘅
           // 「登記／參加」係開支名本身，唔係推廣文案；
           // 推廣訊號少過兩組先豁免，超市優惠推廣照忽略。
           !isGroceryShorthand(lower),
           // Round45：港鐵月票登記／全月通參加簡寫入面嘅
           // 「登記／參加」係開支名本身，唔係推廣文案；推
           // 廣訊號少過兩組先豁免，車費優惠推廣照忽略。
           !isTransportShorthand(lower),
           // Round46：寬頻登記／上台申請簡寫入面嘅「登
           // 記／申請」係開支名本身，唔係推廣文案；推廣
           // 訊號少過兩組先豁免，水電優惠推廣照忽略。
           !isUtilitiesShorthand(lower),
           // Round47：崇光會員登記／購物登記簡寫入面嘅
           // 「登記」係開支名本身，唔係推廣文案；推廣
           // 訊號少過兩組先豁免，購物優惠推廣照忽略。
           !isShoppingShorthand(lower),
           // Round48：戲院會員登記／演唱會報名參加簡
           // 寫入面嘅「登記／報名／參加」係開支名本
           // 身，唔係推廣文案；推廣訊號少過兩組先豁
           // 免，娛樂優惠推廣照忽略。
           !isEntertainmentShorthand(lower),
           // Round49：美容院會員登記／剪髮預約登記簡
           // 寫入面嘅「登記／預約」係開支名本身，唔
           // 係推廣文案；推廣訊號少過兩組先豁免，美
           // 容優惠推廣照忽略。
           !isBeautyShorthand(lower),
           // Round50：診所登記／疫苗預約登記簡寫入面
           // 嘅「登記／預約」係開支名本身，唔係推廣
           // 文案；推廣訊號少過兩組先豁免，醫療優惠
           // 推廣照忽略。
           !isMedicalShorthand(lower),
           // Round51：寵物會員登記／寵物展登記／獸醫
           // 預約登記簡寫入面嘅「登記／預約」係開支名
           // 本身，唔係推廣文案；推廣訊號少過兩組先豁
           // 免，寵物優惠推廣照忽略。
           !isPetShorthand(lower),
           // Round52：聚會登記／派對報名參加簡寫入面
           // 嘅「登記／報名／參加」係開支名本身，唔
           // 係推廣文案；推廣訊號少過兩組先豁免，派
           // 對優惠推廣照忽略。
           !isSocialShorthand(lower),
           // Round53：課程登記／培訓報名／留學申請簡寫入面
           // 嘅「登記／報名／申請」係開支名本身，唔係推廣
           // 文案；推廣訊號少過兩組先豁免，課程優惠推廣照
           // 忽略。
           !isEducationShorthand(lower),
           // Round54：旅行團報名／酒店預訂／機票預訂簡寫入面
           // 嘅「報名／預訂／登記」係開支名本身，唔係推廣
           // 文案；推廣訊號少過兩組先豁免，旅行優惠推廣照
           // 忽略。
           !isTravelShorthand(lower),
           // Round55：訂閱登記／會員登記／訂閱申請簡寫入面嘅
           // 「登記／申請」係開支名本身，唔係推廣文案；推廣
           // 訊號少過兩組先豁免，訂閱優惠推廣照忽略。
           !isSubscriptionShorthand(lower),
           // Round56：租屋登記／租金登記簡寫入面嘅「登記」
           // 係開支名本身，唔係推廣文案；推廣訊號少過兩
           // 組先豁免，租屋優惠推廣照忽略。
           !isRentShorthand(lower),
           // Round58：現金回贈／簽帳簡寫入面嘅「回贈」係交易名本身，唔係推廣文案；推廣訊號少過兩組先豁免，回贈推廣照忽略。
           !isCreditCardShorthand(lower),
           // Round59：銀行回贈／開戶獎賞／戶口月費簡寫入面嘅「回贈／獎賞」係交易名本身，唔係推廣文案；推廣訊號少過兩組先豁免，開戶獎賞推廣照忽略。
           !isBankFeesShorthand(lower),
           // Round60：消費券／錢包回贈簡寫入面嘅「回贈」係交易名本身，唔係推廣文案；推廣訊號少過兩組先豁免，消費券推廣照忽略。
           !isEWalletShorthand(lower),
           // Overnight 2026-12-15 Part A A2：真簽賬尾巴寫
           // 「享5%現金回贈，條款及細則適用」有兩組推廣訊號
           // （回贈＋條款），以前成條當推廣忽略，待確認都冇
           // 得救。「於<商戶>簽賬 <貨幣金額>」係已完成消費
           // 句式，唔係「簽賬滿…賺回贈」門檻推廣，豁免推廣
           // 守衛照入帳；門檻／登記參加等推廣句式唔豁免。
           !isCompletedSpendWithPromoTail(lower),
           promoSignalCount(lower) >= 2 || !containsAny(lower, strongTransactionKeywords) {
            return (.ignored(reason: AppLanguage.text("似係推廣訊息，已忽略", "Looks like a promotional message — ignored")), .promo)
        }

        // Round23：按揭批核／放款通知唔係交易——貸款額幾百萬，
        // 以前「按揭貸款已批核 HKD 4,000,000」「放款已存入律師樓」
        // 會當收入／轉賬入帳，成個帳本即刻爆數。批核／放款字眼
        // 要喺明確完成字眼豁免之前判（「已存入」係放款入律師樓，
        // 唔係自己收入）；真供款扣賬冇批核字眼，唔受影響。
        if isMortgageApprovalNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係按揭批核／放款通知，未有實際交易，已忽略", "Looks like a mortgage approval / drawdown notice — ignored")), .failedOrDue)
        }
        // Round27：裝修貸款批核／放款同按揭一樣唔係交易——
        // 貸款額入咗戶口唔係收入，之後俾裝修公司嗰筆先係
        // 支出；以前「裝修貸款已批核 HKD 200,000」會當支出
        // 入帳。還款／供款扣賬冇批核字眼，唔受影響。
        if isRenovationLoanApprovalNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係裝修貸款批核／放款通知，未有實際交易，已忽略", "Looks like a renovation-loan approval / drawdown notice — ignored")), .failedOrDue)
        }
        // Round30：私人／稅務／學生貸款批核／放款同按揭／
        // 裝修貸款一樣唔係交易——貸款額入戶口唔係收入，
        // 之後每月供款嗰筆先係支出；以前「私人貸款已批核
        // HKD 200,000」會當支出／轉賬入帳爆數。真供款扣賬
        // 有已扣賬／已還款字眼，唔受影響。
        if isDebtLoanApprovalNotice(lower) {
            return (.ignored(reason: AppLanguage.text("似係貸款批核／放款通知，未有實際交易，已忽略", "Looks like a loan approval / drawdown notice — ignored")), .failedOrDue)
        }

        // 2b. 失敗／退票／應繳／最低還款／結單備妥／未來扣賬通知：
        // 錢未郁過，唔入帳。
        // 「自動轉賬失敗：中電 HKD 456.78 未能扣賬」以前會當支出入帳；
        // 賬單到期「應繳 HKD …」、信用卡「最低還款額 HKD …」／
        // "Minimum payment due …"、「結單已備妥」／"statement is ready"
        // 同「將於…扣賬」一樣，係未俾／未扣嘅錢，唔可以當支出或者轉賬。
        // 有明確完成字眼（已扣賬／繳費成功／還款成功…）就照常解析，
        // 唔俾呢度吞咗（例如還款成功訊息順帶提最低還款額）。
        // Round34 修括號：以前 && 優先過 ||，通知判斷完全
        // 唔受明確完成字眼豁免，明細同時寫預算／目標同
        // 已付款／已扣賬（Round31–33 測試）會俾成條吞咗。
        // Overnight round73：「已扣除／充值成功」入咗明確
        // 完成表之後，唔可以連失敗通知都豁免——「付款失敗
        // 手續費 HKD 50 已扣除」跟 round30 CT08 設計鎖定
        // 照舊忽略（isBankFeeCharge 排除失敗）；冇其他完成
        // 字眼嗰陣失敗字眼贏，訂座按金／月費已扣除夾未來
        // 扣賬冇失敗字眼，照常入帳唔受影響。
        if containsAny(lower, failedTransactionKeywords),
           !isBankFeeCharge(lower),
           !containsAny(lower, explicitCompletedTransactionKeywords
               .filter { !["已扣除", "充值成功", "已充值"]
                   .contains($0) }) {
            return (.ignored(reason: AppLanguage.text("似係失敗／應繳通知，未有實際交易，已忽略", "Looks like a failed-payment / amount-due notice — ignored")), .failedOrDue)
        }
        // Overnight round81：「信用卡還款 HKD 8,000 已成功，
        // 積分將於年底到期」金額夾喺還款同成功中間，唔中
        // 「還款成功」子串，以前俾未來到期判斷吞走。
        if !containsAny(lower, explicitCompletedTransactionKeywords),
           !(containsAny(lower, ["還款", "还款"])
             && lower.contains("成功")
             && !containsAny(lower, ["失敗", "失败"])),
           ((containsAny(lower, failedTransactionKeywords)
             && !isBankFeeCharge(lower))
            || isGenericFailedTransactionNotice(lower)
            || containsAny(lower, amountDueNoticeKeywords)
            || isFutureDebitNotice(lower)
            || isPaymentDueNotice(lower)
            || isUnpaidInvoiceNotice(lower)
            || isCarDueNotice(lower)
            || isHomeownerDueNotice(lower)
            || isInvestmentNotice(lower)
            || isWeddingNotice(lower)
            || isBabyNotice(lower)
            || isRenovationNotice(lower)
            || isRetirementNotice(lower)
            || isEmergencyFundNotice(lower)
            || isDebtNotice(lower)
            || isCharityNotice(lower)
            || isSideHustleNotice(lower)
            || isMovingNotice(lower)
            || isImmigrationNotice(lower)
            || isElderlyCareNotice(lower)
            || isDomesticHelperNotice(lower)
            || isSchoolNotice(lower)
            || isFuneralNotice(lower)
            || isLegalNotice(lower)
            || isInsuranceNotice(lower)
            || isFitnessNotice(lower)
            || isHobbyNotice(lower)
            || isDiningNotice(lower)
            || isGroceryNotice(lower)
            || isTransportNotice(lower)
            || isUtilitiesNotice(lower)
            || isShoppingNotice(lower)
            || isEntertainmentNotice(lower)
            || isBeautyNotice(lower)
            || isMedicalNotice(lower)
            || isPetNotice(lower)
            || isSocialNotice(lower)
            || isEducationNotice(lower)
            || isTravelNotice(lower)
            || isSubscriptionNotice(lower)
            || isRentNotice(lower)
            || isSalaryNotice(lower)
            || isCreditCardNotice(lower)
            || isBankFeesNotice(lower)
            || isFPSUnionPayServiceNotice(lower)
            || isBillPaymentServiceNotice(lower)
            || isEWalletNotice(lower)) {
            return (.ignored(reason: AppLanguage.text("似係失敗／應繳通知，未有實際交易，已忽略", "Looks like a failed-payment / amount-due notice — ignored")), .failedOrDue)
        }

        // 2c. 釣魚／詐騙訊息：叫你點擊連結驗證／領取退款，或者戶口
        // 「已被凍結」要你登入連結，唔係真交易，成條忽略。
        // 真收據有明確完成字眼（付款成功…）就照常解析，唔誤殺；
        // 「如非本人操作請致電」呢類真銀行提示冇點擊連結字眼，唔受影響。
        if !containsAny(lower, explicitCompletedTransactionKeywords),
           isPhishingMessage(lower) {
            return (.ignored(reason: AppLanguage.text("似係釣魚／詐騙訊息，已忽略", "Looks like a phishing / scam message — ignored")), .phishing)
        }

        // 3. 搵金額候選，揀最似交易金額嗰個。
        let candidates = amountCandidates(in: message)
        // 同分嗰陣揀最早出現嗰個（交易金額通常喺結餘之前）。
        var bestCandidate: AmountCandidate? = nil
        for candidate in candidates {
            if let current = bestCandidate {
                if candidate.score > current.score {
                    bestCandidate = candidate
                }
            } else {
                bestCandidate = candidate
            }
        }
        guard let best = bestCandidate else {
            return (.ignored(reason: AppLanguage.text("搵唔到有貨幣標記嘅金額", "No amount with a currency marker found")), .noAmount)
        }

        // 純結餘通知：只有結餘金額、冇交易關鍵字。
        // 最佳候選都係強結餘分數（< -40，即結餘字眼貼住金額、冇交易
        // 字眼贏到）嗰陣，就算訊息有交易字眼都忽略：例如交易金額係
        // 零／超大／畸形逗號被拒，剩低結餘金額，唔可以拎結餘當交易入帳。
        // Round16：「簽賬（約 HKD 665）」得一個折合金額嗰陣，（約 嘅
        // 扣分會令佢跌穿 -40 被當純結餘忽略——有交易字眼又冇真結餘
        // 字眼嘅，唔好忽略，照入帳俾用戶確認。
        let hasRealBalanceWording = containsAny(lower, [
            "結餘", "餘額", "可用額", "信用額", "結欠", "尚欠", "應繳",
            "balance", "available", "credit limit", "outstanding",
            "amount due", "total due", "minimum payment"
        ])
        // Overnight round49：結單應繳金額貼住「應繳」分數
        // 跌穿 -40，但同一訊息明講還款成功／已入信用卡
        // 戶口係真還款，唔可以當純結餘吞咗；有明確完成
        // 字眼就照常解析（應繳通知本身冇完成字眼，照忽略）。
        // Overnight round73：「儲值卡充值 HKD 300 成功，餘額
        // HKD 552」金額夾喺充值同成功中間，唔中 explicit
        // completed 嘅「充值成功」，以前當純結餘吞走真充值。
        let hasTopUpSuccess = containsAny(lower, ["充值", "增值"])
            && lower.contains("成功")
        if !containsAny(lower, explicitCompletedTransactionKeywords),
           !hasTopUpSuccess,
           (!hasTransactionKeyword && best.score < 0)
            || (best.score < -40 && (hasRealBalanceWording || !hasTransactionKeyword)) {
            return (.ignored(reason: AppLanguage.text("似係純結餘通知，已忽略", "Looks like a balance-only notice — ignored")), .balanceOnly)
        }

        var reviewReasons: [String] = []

        // 4. 商戶先抽出嚟：方向判斷要知係咪已知消費商戶（見下）。
        var merchant = extractMerchant(from: message) ?? unknownMerchant
        let merchantLower = merchant.lowercased()
        // 已知外賣平台／已知消費商戶：Foodpanda、Deliveroo、KeeTa 等。
        // 呢啲商戶嘅通知好多時冇方向詞（例如「Foodpanda HKD 128.00」
        // 或者銀行寫「轉賬 HKD 128，商戶：Foodpanda」），以前會跌入
        // 「方向唔肯定 → 轉賬＋待確認」，變咗外賣當轉賬。
        let isFoodDeliveryMerchant = containsAny(lower, foodDeliveryMerchantKeywords)
            || containsAny(merchantLower, foodDeliveryMerchantKeywords)
        let knownExpenseMerchant = isKnownExpenseMerchant(merchant: merchant, message: message)

        // 5. 方向：支出 vs 收入／退款。用離最佳金額最近嘅方向詞決定。
        var (direction, directionAmbiguous, nearestIncomeDistance, _) =
            detectDirection(lower: lower, amountRange: best.range)
        // CI 修復：記低最近方向詞嘅原始判斷，尾段守衛用嚟擋
        // 「遠處退款／回贈字眼經分類覆寫拗走貼金額嘅支出」。
        let nearestDirection = direction
        let nearestAmbiguous = directionAmbiguous
        // 強轉賬字眼先至可以將已知消費商戶判做轉賬：轉賬成功／轉帳成功／
        // 還款／增值去戶口（八達通／信用卡／銀包等）。淨係「轉賬」兩個字、
        // 或者冇方向詞，唔算強證據。
        // Round23：按揭還款／供樓係俾銀行嘅住屋開支，唔係信用卡
        // 還款轉賬——以前「按揭還款 HKD 18,500 已扣賬」俾「還款」
        // 強轉賬字眼判做銀行→信用卡轉賬，支出統計完全見唔到供樓。
        // Round30：貸款／分期供款同財務費用係俾銀行／財務
        // 公司嘅支出，唔係信用卡還款轉賬——以前「私人貸款
        // 還款 HKD 5,000 已扣賬」俾「還款」判做銀行→信用卡
        // 轉賬，支出統計見唔到供款，信用卡欠款仲無端端減。
        // 還卡數／結餘轉戶照舊係轉賬。
        let debt = debtKind(in: lower, merchantLower: merchantLower)
        // Round58：信用卡種類早啲判，方向／分類覆寫共用。
        let creditCard = creditCardKind(in: lower, merchantLower: merchantLower)
        // Round59：銀行收費／FPS／入票／利息種類早啲判，方向／分類覆寫共用。
        let bankFees = bankFeesKind(in: lower, merchantLower: merchantLower)
        // Round60：電子錢包種類早啲判，方向／分類覆寫共用。
        let eWallet = eWalletKind(in: lower, merchantLower: merchantLower)
        let isRepaymentOrTopUp = (lower.contains("還款") || lower.contains("增值")
            || lower.contains("充值")
            || eWallet == .topUp || eWallet == .withdraw
            || eWallet == .friendTransfer
            || debt == .cardTransfer || debt == .balanceTransfer
            || creditCard == .repayment || creditCard == .cashAdvance)
            && !isMortgageRepaymentWording(lower)
            && debt != .loanExpense && debt != .feeExpense
            && creditCard != .fee && creditCard != .income
            && creditCard != .spending && creditCard != .installment
        // 八達通增值：OCL*OCTOPUS 商戶描述／Octopus 增值／Mox 卡扣
        // Octopus 商戶都係增值轉賬，唔係消費——就算訊息寫住「消費」
        // （Mox 通知寫法）都唔可以變支出，否則會同八達通 app 嘅
        // 增值轉賬重複入一筆 Octopus -100 待確認支出。
        let octopusTopUp = isOctopusTopUp(merchant: merchant, message: message)
        // CI355：「去旅行／去健身／掃墓八達通增值」抽到
        // 嘅去向詞唔係商戶，增值交易商戶一律八達通
        // （學生八達通增值既有規格一樣）。
        if octopusTopUp, merchant != "樂悠咭",
           !lower.contains("樂悠咭增值") {
            merchant = "八達通"
        } else if octopusTopUp, lower.contains("樂悠咭增值") {
            // CI356：樂悠咭增值商戶保留樂悠咭（Round19/35
            // 規格），學生八達通增值先正規化八達通。
            merchant = "樂悠咭"
        }
        let strongTransfer = hasStrongTransferWording(message)
        if octopusTopUp {
            direction = .transfer
            directionAmbiguous = false
        } else if strongTransfer {
            // 還款／增值：係轉賬（例如信用卡還款、八達通增值），唔再當支出。
            // 呢個情況方向係肯定嘅，唔再標「唔肯定係支出定收入」。
            direction = .transfer
            directionAmbiguous = false
            if knownExpenseMerchant && !isRepaymentOrTopUp {
                reviewReasons.append(AppLanguage.text("已知消費商戶但有強轉賬字眼，當轉帳，請核對", "Known spending merchant but strong transfer wording — treated as a transfer, please check"))
            }
        } else if knownExpenseMerchant && lower.contains("轉入") {
            // 「轉入」對已知消費商戶係強轉賬字眼；對未知商戶就維持原本
            // 收入判斷（例如薪金轉入戶口唔應該變轉賬）。
            direction = .transfer
            directionAmbiguous = false
            reviewReasons.append(AppLanguage.text("已知消費商戶但有強轉賬字眼，當轉帳，請核對", "Known spending merchant but strong transfer wording — treated as a transfer, please check"))
        } else if directionAmbiguous && isWalletNotification(message) && !isRepaymentOrTopUp {
            // Wallet 點卡通知冇方向詞，預設支出（八達通增值上面已先處理）。
            direction = .expense
            directionAmbiguous = false
        } else if knownExpenseMerchant && (directionAmbiguous || direction == .transfer) {
            // 已知消費商戶＋方向唔肯定（冇方向詞／打和／淨係寫「轉賬」／
            // 增值但冇講增值去邊個戶口）：當支出，唔再當轉賬。
            // 方向肯定係收入嗰陣（例如退款）唔入呢度，照舊係收入。
            direction = .expense
            directionAmbiguous = false
        } else if isRepaymentOrTopUp || octopusTopUp {
            // 未知商戶嘅還款／增值維持舊行為：轉賬＋待確認。
            direction = .transfer
            directionAmbiguous = false
        }
        // Round16：外幣兌換（唱錢）係資產搬移唔係消費：「兌換日圓
        // JPY 50,000，扣賬 HKD 2,600」以前當支出，之後喺日本使日圓
        // 再入一次支出，成個旅行雙重計算。要求訊息有外幣金額先觸發，
        // 積分／里數／優惠券兌換唔受影響。
        let isFXExchange = containsAny(lower, ["兌換", "換匯", "唱錢", "currency exchange", "foreign exchange"])
            && !containsAny(lower, ["積分", "里數", "優惠券", "禮券"])
            && candidates.contains { $0.currencyCode != "HKD" }
        if isFXExchange {
            direction = .transfer
            directionAmbiguous = false
            reviewReasons.append(AppLanguage.text("外幣兌換當轉賬（唔係消費），請核對戶口", "Currency exchange treated as a transfer (not spending) — please check the accounts"))
        }
        // Round21：「客戶已付款／客戶付款成功」係客戶俾錢俾自己，
        // 唔係自己俾錢；方向詞「付款」貼住金額會判支出，要拗返做收入。
        // 「向客戶付款」（俾返客戶）唔中呢度，照舊支出。
        if direction == .expense,
           containsAny(lower, ["客戶已付款", "客人已付款", "客戶付款成功", "客人付款成功"]) {
            direction = .income
            directionAmbiguous = false
        }
        // Round23：地產佣金／買樓訂金俾錢嗰陣係業主開支——「佣金」
        // 係薪金收入關鍵字，貼住金額會判收入；有明確付款完成字眼
        // 又冇收款／退款字眼嗰陣拗返支出（地產代理收到佣金入賬
        // 冇付款字眼，照舊收入）。
        if direction == .income || directionAmbiguous,
           containsAny(lower, homeownerExpenseKeywords),
           containsAny(lower, ["已付款", "付款成功", "已扣賬", "已扣款",
                               "已繳付", "繳付成功", "支付成功"]),
           !containsAny(lower, ["收到", "收款", "已入賬", "已入帳",
                                "退款", "refund", "credited", "received"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Round24：投資方向覆寫——買賣本金係資產搬移當轉賬
        // （唔入支出／收入統計，同外幣兌換先例），股息／利息
        // 係收入，證券佣金／存倉費／孖展利息係支出。以前買入
        // 股票當支出、賣出當收入、證券佣金俾「佣金」判收入、
        // 股息冇方向詞變轉賬待確認。費用退款照舊收入，唔拗。
        let investment = investmentKind(in: lower)
        if let investment = investment {
            switch investment {
            case .buy, .sell:
                direction = .transfer
                directionAmbiguous = false
                reviewReasons.append(AppLanguage.text("投資買賣本金當轉賬（唔係消費／收入），請核對戶口", "Investment principal treated as a transfer (not spending / income) — please check the accounts"))
            case .income:
                direction = .income
                directionAmbiguous = false
            case .fee:
                if !containsAny(lower, ["退款", "refund"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round25：婚禮方向覆寫——婚宴訂金／尾款俾「訂金／尾款」
        // 自由工作字眼判做雜費甚至收入、過大禮／人情「轉賬成功」
        // 俾判做自己戶口轉賬、禮金收入冇方向詞變轉賬待確認。
        // 婚禮開支係俾外人嘅錢，轉賬成功都係支出；收到禮金／
        // 人情同訂金退款係收入。信用卡還款／增值照舊轉賬，
        // 唔俾呢度拗走（婚宴簽賬嗰筆已經入咗支出）。
        let wedding = weddingKind(in: lower, merchantLower: merchantLower)
        if let wedding = wedding {
            let weddingIncomeWording = containsAny(lower, [
                "已入賬", "已入帳", "退款", "退回", "refund", "credited"
            ]) || (lower.contains("已收到")
                   && !containsAny(lower, ["已付款", "付款成功",
                                           "已扣賬", "已繳付"]))
            if wedding == .income || weddingIncomeWording {
                direction = .income
                directionAmbiguous = false
            } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                direction = .expense
                directionAmbiguous = false
            }
        }
        // Round26：育兒方向覆寫——陪月／託嬰／產檢「轉賬成功」
        // 係俾外人嘅錢，唔係自己戶口轉賬；奶粉／尿片簡寫冇
        // 方向詞都係支出；生育津貼／新生嬰兒獎勵金冇方向詞
        // 都係收入。退款係收入，信用卡還款／增值照舊轉賬，
        // 唔俾呢度拗走（簽賬嗰筆已經入咗支出）。
        let baby = babyKind(in: lower, merchantLower: merchantLower)
        if let baby = baby {
            let babyIncomeWording = containsAny(lower, [
                "已入賬", "已入帳", "退款", "退回", "refund", "credited"
            ])
            if baby == .income || babyIncomeWording {
                direction = .income
                directionAmbiguous = false
            } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                direction = .expense
                directionAmbiguous = false
            }
        }
        // Round27：裝修方向覆寫——裝修訂金／尾款／期款
        // 「轉賬成功」係俾判頭／裝修公司嘅錢，唔係自己戶口
        // 轉賬；泥水／油漆／翻新簡寫冇方向詞都係支出；裝修
        // 津貼／資助冇方向詞都係收入。退款係收入；裝修貸款
        // 還款係俾銀行嘅住屋開支（同按揭還款一致），唔係
        // 信用卡還款轉賬；信用卡還款／增值照舊轉賬，唔俾
        // 呢度拗走（簽賬嗰筆已經入咗支出）。
        let renovation = renovationKind(in: lower, merchantLower: merchantLower)
        if let renovation = renovation {
            let renovationIncomeWording = containsAny(lower, [
                "已入賬", "已入帳", "退款", "退回", "refund", "credited"
            ])
            if renovation == .income || renovationIncomeWording {
                direction = .income
                directionAmbiguous = false
            } else if isRenovationLoanRepaymentWording(lower)
                        || !containsAny(lower, ["還款", "增值", "repayment"]) {
                direction = .expense
                directionAmbiguous = false
            }
        }
        // Round28：退休方向覆寫——退休金／長俸／年金派發
        // 簡寫冇方向詞都係收入；強積金提取／整合係自己資產
        // 搬移（同賣出投資本金先例），「已入賬」都唔係收入，
        // 唔好成筆幾十萬當收入爆數；年金保費／自願性供款
        // 「轉賬成功」係俾保險公司／受託人嘅支出，退款先係
        // 收入（供款入賬係入強積金戶口，照舊支出）。信用卡
        // 還款／增值照舊轉賬，唔俾呢度拗走。
        let retirement = retirementKind(in: lower, merchantLower: merchantLower)
        if let retirement = retirement {
            switch retirement {
            case .transfer:
                direction = .transfer
                directionAmbiguous = false
                reviewReasons.append(AppLanguage.text("強積金提取／整合當轉賬（唔係收入／支出），請核對戶口", "MPF withdrawal / consolidation treated as a transfer (not income / spending) — please check the accounts"))
            case .income, .otherIncome:
                if !containsAny(lower, ["還款", "增值", "repayment"])
                    || containsAny(lower, ["已入賬", "已入帳", "已存入",
                                            "credited", "deposited"]) {
                    direction = .income
                    directionAmbiguous = false
                }
            case .expense, .social:
                if containsAny(lower, ["退款", "退回", "refund"]) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round29：緊急基金方向覆寫——存入／提取緊急基金
        // 係自己戶口之間搬移（同強積金提取／買入投資先例），
        // 「已扣賬／已入賬」都唔係支出／收入，唔好存錢當使錢、
        // 攞應急錢當收入爆數；緊急基金利息／緊急援助金係
        // 收入，捐款俾緊急基金係俾外人嘅雜費支出（退款先係
        // 收入）。信用卡還款／增值照舊轉賬，唔俾援助／利息
        // 拗走。
        let emergencyFund = emergencyFundKind(in: lower, merchantLower: merchantLower)
        if let emergencyFund = emergencyFund {
            switch emergencyFund {
            case .transferIn, .transferOut:
                direction = .transfer
                directionAmbiguous = false
                reviewReasons.append(AppLanguage.text("緊急基金存入／提取當轉賬（唔係支出／收入），請核對戶口", "Emergency-fund deposit / withdrawal treated as a transfer (not spending / income) — please check the accounts"))
            case .aidIncome, .interestIncome:
                if !containsAny(lower, ["還款", "增值", "repayment"])
                    || containsAny(lower, ["已入賬", "已入帳", "已存入",
                                            "credited", "deposited"]) {
                    direction = .income
                    directionAmbiguous = false
                }
            case .donation:
                if containsAny(lower, ["退款", "退回", "refund"]) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round30：債務方向覆寫——還卡數／結餘轉戶係銀行
        // →信用卡轉賬（簽賬嗰陣已經入咗支出，唔好雙重
        // 計算）；私人／稅務／學生貸款供款、分期付款、財務
        // 費用／循環利息／遲繳費係俾外人嘅支出（退款先係
        // 收入）；朋友還錢／還款回贈係收入。按揭／裝修貸款／
        // 車貸喺 debtKind 排除，照舊跟返各自輪次。
        if let debt = debt {
            switch debt {
            case .cardTransfer, .balanceTransfer:
                direction = .transfer
                directionAmbiguous = false
            case .loanExpense, .feeExpense:
                if containsAny(lower, ["退款", "退回", "refund"]) {
                    direction = .income
                    directionAmbiguous = false
                } else {
                    direction = .expense
                    directionAmbiguous = false
                }
            case .income:
                direction = .income
                directionAmbiguous = false
            }
        }
        // Round31：慈善方向覆寫——捐款／月捐／助養／賣旗
        // 「轉賬成功」係俾慈善機構嘅雜費支出，唔係自己戶口
        // 轉賬；機構多謝／收妥確認一樣係已俾嘅錢。收到捐款／
        // 籌款收入／捐款退款係收入。信用卡還款喺 charityKind
        // 排除，照舊轉賬唔雙重計算。
        let charity = charityKind(in: lower, merchantLower: merchantLower)
        if let charity = charity {
            switch charity {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round32：副業方向覆寫——二手賣出／代購團購／
        // 市集擺檔／廣告收益／補習收入「轉賬成功」係買家
        // 俾錢俾自己，係薪金收入唔係自己戶口轉賬；入貨／
        // 檔租／寄賣佣金係俾外人嘅雜費支出，入貨退款先係
        // 收入。信用卡還款喺 sideHustleKind 排除，照舊轉賬。
        let sideHustle = sideHustleKind(in: lower, merchantLower: merchantLower)
        if let sideHustle = sideHustle {
            switch sideHustle {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round33 compile sweep 修 Round32：副業課程／副業書
        // 係教育支出，sideHustleKind 排除咗佢哋，但裸「副業」
        // 喺收入方向詞表入面貼住金額，同「付款」距離打和，
        // 方向跌做轉賬待確認。明講收入／已入賬（教課程收錢）
        // 唔入呢度；課程退款係收入。
        if containsAny(lower, ["副業課程", "副業書"]),
           !containsAny(lower, ["收入", "收益", "已入賬", "已入帳",
                                "credited"]) {
            direction = containsAny(lower, ["退款", "退回", "refund"])
                ? .income : .expense
            directionAmbiguous = false
        }
        // Round33：搬屋方向覆寫——搬屋公司／迷你倉／租金
        // 按金／交吉清潔「轉賬成功」係俾外人嘅家居支出，
        // 唔係自己戶口轉賬；退租按金退回／收到租客按金係
        // 收入（跟返家居分類，唔當薪金）。信用卡還款／
        // 搬屋津貼喺 movingKind 排除，照舊轉賬／薪金。
        let moving = movingKind(in: lower, merchantLower: merchantLower)
        if let moving = moving {
            switch moving {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, movingIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round34：移民方向覆寫——簽證費／移民顧問／護照
        // 續期「轉賬成功」係俾外人嘅雜費支出，唔係自己戶口
        // 轉賬；簽證費／醫療附加費退款係收入（跟返雜費）。
        // 信用卡還款／移民津貼／強積金永久離港提取喺
        // immigrationKind 排除，照舊轉賬／薪金／資產轉賬。
        let immigration = immigrationKind(in: lower, merchantLower: merchantLower)
        if let immigration = immigration {
            switch immigration {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, immigrationIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round35：護老方向覆寫——院舍月費／社區照顧券
        // 自付額／暫託費「轉賬成功」係俾外人嘅醫療支出，
        // 唔係自己戶口轉賬；院舍按金退回／院舍費退款係
        // 收入（跟返醫療）。排喺搬屋之後：院舍按金唔俾
        // 裸「按金」搬屋表搶做家居。津貼／捐款／外傭／
        // 樂悠咭喺 elderlyCareKind 排除，照舊薪金／慈善
        // 雜費／家居／交通轉賬。
        let elderlyCare = elderlyCareKind(in: lower, merchantLower: merchantLower)
        if let elderlyCare = elderlyCare {
            switch elderlyCare {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, elderlyCareIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round36：外傭方向覆寫——外傭月薪／膳食津貼／
        // 長期服務金「轉賬成功」係俾姐姐嘅家居支出，唔係
        // 自己份糧收入，亦唔係自己戶口轉賬；中介費／
        // 機票退款係收入（跟返家居）。排喺移民之後：外傭
        // 簽證費唔俾移民表搶做雜費。自己份糧／膳食津貼／
        // 長期服務金（冇外傭字眼）、捐款、陪月、照顧者
        // 津貼喺 domesticHelperKind 排除，照舊薪金／慈善
        // 雜費／育兒家居。
        let domesticHelper = domesticHelperKind(in: lower, merchantLower: merchantLower)
        if let domesticHelper = domesticHelper {
            switch domesticHelper {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, domesticHelperIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round37：學校方向覆寫——學校雜費／學校債券／
        // 提名權／家教會費／訂飯費「轉賬成功」係俾學校
        // 嘅教育支出，唔係自己戶口轉賬，亦唔俾「債券」
        // 投資表搶做其他；學校債券／學費退款係收入（跟
        // 返教育），學生津貼／上網費津貼／持續進修基金
        // 資助係收入（歸薪金）。排喺外傭之後、搬屋按金
        // 之前嘅效果靠 schoolKind 排除：學校薪金（教師
        // 收入）、捐款俾學校（慈善雜費）、學校飯堂（餐
        // 飲）、補習收入（副業薪金）、學生八達通增值
        // （交通轉賬）、學生簽證／學歷認證（移民雜費）、
        // 學生貸款還款（債務教育）全部唔入。學校收到
        // 雜費入賬（供應商收入）喺 schoolKind 排除，
        // 方向交返通用判斷、分類照歸教育。
        let school = schoolKind(in: lower, merchantLower: merchantLower)
        if let school = school {
            switch school {
            case .refund, .allowance:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, schoolRefundKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round38：喪禮方向覆寫——殯儀費／龕位費／帛金
        // 「轉賬成功」係俾殯儀館／家屬嘅社交支出，唔係
        // 自己戶口轉賬；收到帛金／殯儀費退款係收入（跟
        // 返社交），殮葬費津貼係收入（歸薪金）。排喺學校
        // 之後嘅效果靠 funeralKind 排除：殯儀館薪金／
        // 恩恤金（薪金）、捐款（慈善雜費）、寵物火化
        // （雜費）、人壽保險賠償（家居）、遺產遺囑
        // （其他）、信用卡還款全部唔入。殯儀館收到殯儀
        // 費入賬（供應商收入）喺 funeralKind 排除，方向
        // 交返通用判斷、分類照歸社交。
        let funeral = funeralKind(in: lower, merchantLower: merchantLower)
        if let funeral = funeral {
            switch funeral {
            case .income, .allowance:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, funeralIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round39：法律方向覆寫——律師費／訴訟費／法庭
        // 罰款／調解仲裁費「轉賬成功」係俾律師樓／法庭
        // 嘅其他支出，唔係自己戶口轉賬；賠償金／和解金／
        // 訟費補償／律師費退款／保釋金退回係收入（跟返
        // 其他）。排喺喪禮之後嘅效果靠 legalKind 排除：
        // 買樓律師費（家居）、移民律師費（雜費）、證婚
        // 律師費（社交）、公證費（雜費）、定額罰款（交
        // 通）、保險賠償（家居／醫療）、律師薪金（薪
        // 金）、捐款、信用卡還款全部唔入。律師樓收到律
        // 師費入賬（供應商收入）喺 legalKind 排除，方
        // 向交返通用判斷、分類照歸其他。
        let legal = legalKind(in: lower, merchantLower: merchantLower)
        if let legal = legal {
            switch legal {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, legalIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round40：保險方向覆寫——保費／續保「轉賬成功」
        // 係俾保險公司嘅錢，唔係自己戶口轉賬；保險賠償／
        // 理賠／保費退款／退保金／滿期金／保單紅利係收入
        // （跟返保險性質分類）。排喺法律之後嘅效果靠
        // insuranceKind 排除：強積金（宏利強積金）、年金
        // 派發、投資買賣（宏利基金）、保險課程、保險津
        // 貼、工傷賠償、捐款、信用卡還款全部唔入；保險
        // 代理佣金係薪金收入，唔俾「經紀佣金」投資費用
        // 判做支出。保險公司收到保費入賬（供應商收入）
        // 喺 insuranceKind 判做收入，分類照跟性質。
        let insurance = insuranceKind(in: lower, merchantLower: merchantLower)
        if let insurance = insurance {
            switch insurance {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, insuranceIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, insuranceSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round41：健身方向覆寫——健身月費／瑜伽堂／場地
        // 租用「轉賬成功」係俾健身中心／康文署嘅錢，唔係
        // 自己戶口轉賬；會籍／堂費退款係收入（跟返娛樂）。
        // 排喺保險之後嘅效果靠 fitnessKind 排除：健身保
        // 險（家居）、兒童游泳班／足球班（教育）、物理治
        // 療（醫療）、健身津貼同教練收入（薪金）、捐款、
        // 信用卡還款全部唔入。健身中心收到月費入賬（供應
        // 商收入）喺 fitnessKind 判做收入，分類照娛樂。
        let fitness = fitnessKind(in: lower, merchantLower: merchantLower)
        if let fitness = fitness {
            switch fitness {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, fitnessIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, fitnessSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round42：興趣方向覆寫——工作坊費／興趣堂費／
        // 營地費「轉賬成功」係俾工作坊／營地嘅錢，唔係
        // 自己戶口轉賬；工作坊／門票退款係收入（跟返娛
        // 樂）。排喺健身之後嘅效果靠 hobbyKind 排除：兒
        // 童興趣班（教育）、婚禮攝影（社交）、手作收入
        // （副業薪金）、興趣導師收入（薪金）、捐款、信
        // 用卡還款全部唔入。工作坊收到堂費入賬（供應商
        // 收入）喺 hobbyKind 判做收入，分類照娛樂。
        let hobby = hobbyKind(in: lower, merchantLower: merchantLower)
        if let hobby = hobby {
            switch hobby {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, hobbyIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, hobbySalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round43：餐飲方向覆寫——餐費／訂枱訂金／到會
        // 「轉賬成功」係俾餐廳嘅錢，唔係自己戶口轉賬；
        // 餐飲／外賣退款係收入（跟返餐飲）。排喺興趣之
        // 後嘅效果靠 diningKind 排除：婚宴百日宴喪宴謝
        // 師宴（社交／教育）、學校午膳（教育）、外傭膳
        // 食津貼（家居）、烹飪工作坊咖啡拉花（娛樂）、
        // 寵物食品（雜費）、外賣車手收入同平台抽佣（薪
        // 金／雜費）、餐飲津貼廚師收入（薪金）、捐款、
        // 信用卡還款全部唔入。餐廳收到餐費入賬（供應商
        // 收入）喺 diningKind 判做收入，分類照餐飲。
        // GH354：下面各主題 salary else-if 一律加
        // domesticHelper == nil 守衛——diningKind 排除
        // 外傭膳食津貼之後，else-if 嘅裸「膳食津貼」
        // 又搶返做薪金收入（run354 Round36 紅，方向
        // 同分類兩條鏈都係）；外傭買餸／交通津貼同理。
        // 外傭主題已判方向／分類，唔俾後面津貼表覆寫。
        let dining = diningKind(in: lower, merchantLower: merchantLower)
        if let dining = dining {
            switch dining {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, diningIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, diningSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round44：買餸方向覆寫——買餸錢／菜檔錢「轉
        // 賬成功」係俾超市街市嘅錢，唔係自己戶口轉賬；
        // 超市／買餸退款係收入（跟返超市）。排喺餐飲之
        // 後嘅效果靠 groceryKind 排除：外食餐費（餐
        // 飲）、便利店（便利店）、萬寧屈臣氏（購物）、
        // 寵物食品（雜費）、營養奶粉（醫療）、生果金
        // （薪金）、外傭買餸（家居）、超市收入買餸津貼
        // （薪金）、捐款、信用卡還款全部唔入。街市檔主
        // 收到買餸錢入賬（供應商收入）喺 groceryKind
        // 判做收入，分類照超市。
        let grocery = groceryKind(in: lower, merchantLower: merchantLower)
        if let grocery = grocery {
            switch grocery {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, groceryIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, grocerySalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round45：交通方向覆寫——車費／月票「轉賬成功」
        // 係俾港鐵巴士的士嘅錢，唔係自己戶口轉賬；車費
        // ／月票退款係收入（跟返交通）。排喺買餸之後嘅
        // 效果靠 transportKind 排除：婚車（社交）、校巴
        // （教育）、外傭交通費（家居）、寵物的士（雜
        // 費）、機票旅行（旅遊）、車保（保險預檢）、交
        // 通補貼司機收入（薪金）、捐款、信用卡還款全部
        // 唔入；八達通增值有「增值」字眼唔拗，照舊轉
        // 賬。營運商收到車費入賬（供應商收入）喺
        // transportKind 判做收入，分類照交通。
        let transport = transportKind(in: lower, merchantLower: merchantLower)
        if let transport = transport {
            switch transport {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, transportIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, transportSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round46：水電煤寬頻電話方向覆寫——電費／寬
        // 頻「轉賬成功」係俾中電港燈煤氣水務寬頻電訊
        // 公司嘅錢，唔係自己戶口轉賬；電費／寬頻退款
        // 同按金退回係收入（跟返家居水電）。排喺交通
        // 之後嘅效果靠 utilitiesKind 排除：電動車充電
        // （交通）、上網費津貼電費補貼（薪金）、外傭
        // 電話費（家居）、水電工程裝修（家居）、寬頻
        // 電視訂閱、煤氣爐電器購物、信用卡還款全部唔
        // 入。供應商收到電費入賬（供應商收入）喺
        // utilitiesKind 判做收入，分類照家居水電。
        let utilities = utilitiesKind(in: lower, merchantLower: merchantLower)
        if let utilities = utilities {
            switch utilities {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, utilitiesIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, utilitiesSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round47：購物方向覆寫——網購／買衫／化妝品
        // 「轉賬成功」係俾商戶嘅錢，唔係自己戶口轉
        // 賬；購物／退貨退款係收入（跟返開支分類）。
        // 排喺水電之後嘅效果靠 shoppingKind 排除：餐
        // 飲買餸交通水電健身興趣醫療育兒裝修學校外傭
        // 寵物保險訂閱戲院入貨副業、購物津貼售貨員薪
        // 金（薪金）、信用卡還款全部唔入。商戶收到購
        // 物入賬（商戶收入）喺 shoppingKind 判做收
        // 入，分類照跟性質。
        let shopping = shoppingKind(in: lower, merchantLower: merchantLower)
        if let shopping = shopping {
            switch shopping {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, shoppingIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, shoppingSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round48：娛樂方向覆寫——戲飛／演唱會門票
        // ／主題公園／KTV／課金「轉賬成功」係俾場
        // 館平台嘅錢，唔係自己戶口轉賬；戲院演唱會
        // 退款同中獎派彩係收入（跟返開支分類）。排
        // 喺購物之後嘅效果靠 entertainmentKind 排
        // 除：餐飲買餸交通水電健身興趣醫療育兒學校
        // 外傭寵物保險軟件訂閱直播打賞入貨副業、娛
        // 樂津貼售票員薪金（薪金）、信用卡還款全部
        // 唔入；投注戶口增值有「增值」字眼唔拗，照
        // 舊轉賬。場館收到門票入賬（供應商收入）喺
        // entertainmentKind 判做收入，分類照跟性
        // 質。
        let entertainment = entertainmentKind(
            in: lower, merchantLower: merchantLower)
        if let entertainment = entertainment {
            switch entertainment {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, entertainmentIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, entertainmentSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round49：美容方向覆寫——剪髮／facial／美
        // 甲／脫毛「轉賬成功」係俾美容院髮廊嘅錢，
        // 唔係自己戶口轉賬；美容剪髮療程退款回贈係
        // 收入（跟返開支分類）。排喺娛樂之後嘅效果
        // 靠 beautyKind 排除：餐飲買餸交通水電健身
        // 醫療育兒學校外傭寵物汽車婚禮喪禮保險訂閱
        // 入貨副業、美容津貼美容師薪金（薪金）、信
        // 用卡還款全部唔入。美容院收到療程入賬（供
        // 應商收入）喺 beautyKind 判做收入，分類照
        // 跟性質。
        let beauty = beautyKind(
            in: lower, merchantLower: merchantLower)
        if let beauty = beauty {
            switch beauty {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, beautyIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, beautySalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round50：醫療方向覆寫——睇醫生／診金／藥
        // 費／牙醫「轉賬成功」係俾診所醫院藥房嘅
        // 錢，唔係自己戶口轉賬；醫療診金藥費退款回
        // 贈係收入（跟返開支分類）。排喺美容之後嘅
        // 效果靠 medicalKind 排除：餐飲買餸交通水電
        // 健身美容育兒學校外傭寵物保險捐款訂閱入貨
        // 副業、醫療津貼醫生護士薪金（薪金）、信用
        // 卡還款全部唔入。診所收到診金入賬（供應商
        // 收入）喺 medicalKind 判做收入，分類照跟
        // 性質。
        let medical = medicalKind(
            in: lower, merchantLower: merchantLower)
        if let medical = medical {
            switch medical {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, medicalIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, medicalSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round51：寵物方向覆寫——寵物開支／毛孩／
        // 貓糧／獸醫「轉賬成功」係俾寵物店獸醫嘅
        // 錢，唔係自己戶口轉賬；寵物貓糧獸醫退款回
        // 贈係收入（跟返開支分類雜費）。排喺醫療之
        // 後嘅效果靠 petKind 排除：餐飲咖啡店買餸交
        // 通水電健身美容學校外傭保險捐款機票移民訂
        // 閱入貨副業、寵物津貼獸醫薪金（薪金）、寵
        // 物保險賠償（保險輪次）、信用卡還款全部唔
        // 入。寵物店收到貓糧入賬（供應商收入）喺
        // petKind 判做收入，分類照跟性質。
        let pet = petKind(
            in: lower, merchantLower: merchantLower)
        if let pet = pet {
            switch pet {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, petIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, petSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round52：社交方向覆寫——利是／聚會／聚餐
        // ／派對／送禮／夾錢「轉賬成功」係俾親友同
        // 場地嘅錢，唔係自己戶口轉賬；收利是／收紅
        // 包／聚會派對退款係收入（跟返社交）。排喺
        // 寵物之後嘅效果靠 socialKind 排除：婚禮禮
        // 金帛金喪禮滿月百日宴謝師宴退休歡送（既有
        // 社交輪次）、外傭利是（家居）、校友會費
        // （教育）、超市禮券（超市）、花束手信（購
        // 物）、生日蛋糕（餐飲）、慈善晚宴捐款（雜
        // 費）、社交津貼開工利是（薪金）、信用卡還
        // 款全部唔入。場地收到聚會費入賬（供應商收
        // 入）喺 socialKind 判做收入，分類照跟性質。
        let social = socialKind(
            in: lower, merchantLower: merchantLower)
        if let social = social {
            switch social {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, socialIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, socialSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round53：教育方向覆寫——教育開支／網課／
        // 培訓費／進修費／教材費「轉賬成功」係俾培
        // 訓機構／學習平台嘅錢，唔係自己戶口轉賬；
        // 課程培訓退款係收入（跟返教育）。排喺社交
        // 之後嘅效果靠 educationKind 排除：學校學費
        // 雜費（學校輪次）、工作坊興趣堂（娛樂）、
        // 外傭培訓（家居）、託嬰（教育育兒）、捐款
        // 俾學校（慈善雜費）、補習收入（副業薪金）、
        // 學生八達通（交通轉賬）、學歷認證（移民雜
        // 費）、教育基金儲蓄（自己戶口搬移）、教育
        // 津貼培訓資助講師收入（薪金）、信用卡還款
        // 全部唔入。培訓中心收到課程費入賬（供應商
        // 收入）喺 educationKind 判做收入，分類照
        // 跟性質。
        let education = educationKind(
            in: lower, merchantLower: merchantLower)
        if let education = education {
            switch education {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, educationIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, educationSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round54：旅行方向覆寫——旅行開支／機票／
        // 酒店／旅行團「轉賬成功」係俾航空公司／酒
        // 店／旅行社嘅錢，唔係自己戶口轉賬；機票酒
        // 店旅行團退款係收入（跟返性質分類）。排喺
        // 教育之後嘅效果靠 travelKind 排除：旅遊保
        // 險（保險家居）、簽證護照（移民雜費）、外
        // 傭機票（家居）、學校旅行遊學（教育）、蜜
        // 月旅行婚宴酒店（社交）、寵物酒店（雜
        // 費）、酒店按金預授權（凍結額度）、兌換外
        // 幣積分兌換（轉賬）、漫遊費（水電家居）、
        // 旅遊津貼出差津貼導遊收入（薪金）、信用卡
        // 還款全部唔入。酒店旅行社收到訂房旅行團費
        // 入賬（供應商收入）喺 travelKind 判做收
        // 入，分類照跟性質。
        let travel = travelKind(
            in: lower, merchantLower: merchantLower)
        if let travel = travel {
            switch travel {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, travelIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, travelSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round55：訂閱方向覆寫——訂閱費／Netflix／
        // iCloud／自動續訂「轉賬成功」係俾平台嘅錢，
        // 唔係自己戶口轉賬；訂閱退款回贈係收入（跟
        // 返訂閱）。排喺旅行之後嘅效果靠
        // subscriptionKind 排除：健身會籍娛樂、寬頻
        // 電話家居、超市會員超市、龕位年費社交、律
        // 師會年費其他、校友會費教育、月捐慈善雜
        // 費、認購新股基金投資其他、YouTube 廣告收
        // 益副業薪金、訂閱津貼薪金、信用卡還款全部
        // 唔入。平台收到訂閱費入賬（供應商收入）喺
        // subscriptionKind 判做收入，分類照跟訂閱。
        let subscription = subscriptionKind(
            in: lower, merchantLower: merchantLower)
        if let subscription = subscription {
            switch subscription {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, subscriptionIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, subscriptionSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round56：租金方向覆寫——租金／交租／公屋
        // 租金「轉賬成功」係俾業主／房委會嘅錢，唔係
        // 自己戶口轉賬；租金退款／收租係收入（跟返家
        // 居）。排喺訂閱之後嘅效果靠 rentKind 排除：供
        // 樓按揭（業主）、按金迷你倉（搬屋）、車位租
        // 車（交通）、學生宿舍（教育）、場地租用（娛
        // 樂）、商舖餐廳酒店等商用租金（雜費）、租金
        // 津貼（薪金）、信用卡還款全部唔入。業主收到
        // 租金入賬（供應商收入）喺 rentKind 判做收
        // 入，分類照跟家居。
        let rent = rentKind(in: lower, merchantLower: merchantLower)
        if let rent = rent {
            switch rent {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                if containsAny(lower, ["退款", "退回", "refund"]),
                   !containsAny(lower, rentIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        } else if domesticHelper == nil,
                   containsAny(lower, rentSalaryKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Round57：薪金方向覆寫——薪金／出糧／花紅
        // 「轉賬成功」係僱主出糧俾自己，唔係自己戶口
        // 轉賬；人工成本／招聘費係僱主俾出去嘅支出。
        // 排喺租金之後嘅效果靠 salaryKind 排除：強積
        // 金薪俸稅（其他）、外傭人工（家居）、證券地
        // 產佣金（投資家居）、薪金貸款（債務）、租金
        // 津貼（租金段已判收入）、信用卡還款全部唔
        // 入。糧單寫扣除強積金嗰陣唔入呢度，照舊跟
        // Round15 實收規格。
        let salary = salaryKind(
            in: lower, merchantLower: merchantLower)
        if let salary = salary {
            switch salary {
            case .income:
                direction = .income
                directionAmbiguous = false
            case .expense:
                // Round58 sweep：人工成本／招聘費回贈同
                // 退款一樣係支出退回收入，唔係再俾多次。
                if containsAny(lower, ["退款", "退回", "回贈", "refund"]),
                   !containsAny(lower, salaryIncomeKeywords) {
                    direction = .income
                    directionAmbiguous = false
                } else if !containsAny(lower, ["還款", "增值", "repayment"]) {
                    direction = .expense
                    directionAmbiguous = false
                }
            }
        }
        // Round58：信用卡方向覆寫——簽帳碌卡消費／
        // 年費財務費用利息遲繳費／分期供款係支出；
        // 現金回贈積分兌換現金／年費退回係收入；還
        // 款找數自動還款係銀行→信用卡轉賬（簽賬嗰
        // 陣已入支出，唔雙重計算）；預借現金現金透
        // 支係信用卡→銀行轉賬（借返嚟嘅錢唔係收入，
        // 之後還款再轉賬）；積分兌換禮券里數係轉賬
        // 待確認（跟積分兌換機票先例）。零售商戶簽
        // 帳回贈、信用卡捐款、八達通增值喺
        // creditCardKind 排除，照跟商戶／慈善／交通。
        if let creditCard = creditCard {
            switch creditCard {
            case .spending, .fee, .installment:
                if containsAny(lower, ["退款", "退回", "refund"]) {
                    direction = .income
                    directionAmbiguous = false
                } else {
                    direction = .expense
                    directionAmbiguous = false
                }
            case .income:
                direction = .income
                directionAmbiguous = false
            case .repayment, .cashAdvance:
                direction = .transfer
                directionAmbiguous = false
                if creditCard == .cashAdvance {
                    reviewReasons.append(AppLanguage.text("預借現金當轉賬（唔係收入），請核對戶口", "Cash advance treated as a transfer (not income) — please check the accounts"))
                }
            case .pointsTransfer:
                direction = .transfer
                directionAmbiguous = true
            }
        }
        // Round59：銀行方向覆寫——戶口月費低結餘費跨
        // 行提款費電匯手續費支票簿費退票費外幣兌換差
        // 價係支出；FPS轉數快轉帳係轉賬（唔係消費，
        // 商戶付款／收款喺 bankFeesKind 排除）；入票
        // 支票存入、活期定期利息、銀行回贈開戶獎賞係
        // 收入。收費退款退回照收入；信用卡還款增值喺
        // kind 排除，照舊轉賬唔雙重計算。
        if let bankFees = bankFees {
            switch bankFees {
            case .fee:
                if containsAny(lower, ["退款", "退回", "refund"]) {
                    direction = .income
                    directionAmbiguous = false
                } else {
                    direction = .expense
                    directionAmbiguous = false
                }
            case .fpsTransfer:
                direction = .transfer
                directionAmbiguous = false
            case .chequeDeposit, .interestIncome, .bankIncome:
                direction = .income
                directionAmbiguous = false
            }
        }
        // Round60：電子錢包方向覆寫——AlipayHK／PayMe／
        // WeChat Pay增值充值、錢包提現至銀行、轉帳俾朋友
        // 係自己錢搬移當轉賬（商戶消費嗰筆先係支出，唔雙
        // 重計算）；政府電子消費券派發、積分／回贈入錢包
        // 係外部俾嘅錢當收入其他，唔係薪金。增值退款退回
        // 照收入；錢包付款商戶消費喺 eWalletKind 排除。
        if let eWallet = eWallet, !octopusTopUp {
            switch eWallet {
            case .topUp, .withdraw, .friendTransfer:
                if containsAny(lower, ["退款", "退回", "refund"]) {
                    direction = .income
                } else {
                    direction = .transfer
                }
                directionAmbiguous = false
            case .voucherIncome, .walletIncome:
                direction = .income
                directionAmbiguous = false
            case .fee:
                // Round61 sweep：增值提現手續費係支出，
                // 退款先係收入。
                direction = containsAny(
                    lower, ["退款", "退回", "refund"])
                    ? .income : .expense
                directionAmbiguous = false
            }
        }
        // Round66：交易生命週期方向覆寫——沖正／交易撤銷／
        // 拒付成功入賬／部分退款係錢返嚟，收入抵銷原支出
        // （金額揀沖正／拒付／退款額，唔係原交易額，見金額
        // 計分標籤）；拒付撤銷後銀行重新扣賬係錢再出去，
        // 支出，唔俾「拒付／reversal」收入字眼拗走；沖正／
        // 拒付手續費係費用支出。作廢／凍結解除／處理中喺
        // 入口已忽略，唔入呢度。
        if isChargebackRedebit(lower)
            || (containsAny(lower, ["沖正", "拒付", "chargeback",
                                    "reversal"])
                && containsAny(lower, ["手續費", "服務費", "fee"])) {
            direction = .expense
            directionAmbiguous = false
        } else if containsAny(lower, lifecycleIncomeKeywords) {
            direction = .income
            directionAmbiguous = false
        }
        // Overnight round41：酒店／租車按金已退回係收入，
        // 金額夾喺按金同已退回中間（「酒店按金 HKD 2,000
        // 已退回你的信用卡」）唔中按金已退回連寫詞，
        // travelKind 又排除酒店按金，之前俾娛樂種類覆寫
        // 做支出靜默入帳。未退回／將退回喺入口已忽略。
        if containsAny(lower, ["按金", "押金", "deposit"]),
           containsAny(lower, ["已退回", "已退還", "退回你的",
                               "退回您的", "已退回你的",
                               "deposit refunded",
                               "deposit has been refunded",
                               "deposit returned"]),
           !containsAny(lower, ["預授權", "授權凍結",
                                "pre-authorization",
                                "preauthorization"]) {
            direction = .income
            directionAmbiguous = false
        }
        // CI 修復：FPS 商戶付款（轉數快付款＋收款人：
        // 商戶）係支出，唔俾「收款人」標籤入面嘅收款
        // 字眼經供應商收入判斷拗做收入。
        if isFPSMerchantPayment(lower) {
            direction = .expense
            directionAmbiguous = false
        }
        // Overnight round49：繳費成功夾「收款機構：中電」
        // 標籤入面嘅收款字眼以前拗做收入靜默入帳（同 FPS
        // 商戶付款同一問題）；繳費完成係俾出去嘅錢。
        if containsAny(lower, ["收款機構", "收款机构"]),
           containsAny(lower, ["繳費成功", "繳付成功",
                               "付款成功", "已繳費", "已繳付",
                               "已付款", "已扣賬"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Overnight round49：轉賬至自己／其他銀行戶口係
        // 自己錢搬移當轉賬；以前「Fusion Bank：轉賬至
        // 恒生戶口已成功」俾商戶名 Fusion（超市）拗做
        // 支出靜默入帳。轉賬俾人（俾／收款人）唔入呢度。
        if (containsAny(lower, ["轉賬至", "轉帳至", "轉賬到",
                                "轉帳到"])
            // 金額夾中間寫法：「轉賬 HKD 2,500 至恒生戶口」
            || (containsAny(lower, ["轉賬", "轉帳"])
                && containsAny(lower, ["至", "到"])
                && containsAny(lower, [
                    "銀行戶口", "恒生戶口", "滙豐戶口", "匯豐戶口",
                    "中銀戶口", "渣打戶口", "東亞戶口", "自己戶口",
                    "本人戶口", "儲蓄戶口", "支票戶口", "活期戶口"
                ]))),
           containsAny(lower, ["戶口", "賬戶", "帐户", "賬號"]),
           !containsAny(lower, ["俾", "畀", "收款人"]) {
            direction = .transfer
            directionAmbiguous = false
        }
        // Overnight round49：定期存款到期本金返自己戶口
        // 係自己錢搬移當轉賬（同本息總額轉賬、開立定期
        // 轉賬一致）；以前「定期存款到期，本金已入賬」
        // 當收入靜默入帳，同開立嗰筆轉賬雙重計算。
        // 定期利息冇本金字眼，照舊收入。
        if containsAny(lower, ["定期存款", "定存"]),
           lower.contains("本金"),
           containsAny(lower, ["已入賬", "已入帳", "已存入",
                               "credited"]) {
            direction = .transfer
            directionAmbiguous = false
        }
        // Overnight round57：援助金／寬減抵扣／索償賠付／
        // 持續進修基金發放係外部俾嘅錢入嚟，以前俾醫療／
        // 差餉／保險商戶種類拗做支出靜默入帳（英文 claim
        // paid into account 一樣）。同時寫明實際繳付／
        // 已扣賬嗰陣入帳係俾出去嗰筆，唔入呢度。
        if containsAny(lower, ["援助金", "寬減", "索償",
                               "持續進修基金", "insurance claim",
                               "medical claim"]),
           containsAny(lower, ["已存入", "已入賬", "已入帳",
                               "已抵扣", "已賠付", "已發放",
                               "paid into your account",
                               "has been paid"]),
           !containsAny(lower, ["實際繳付", "實際付款",
                                "已扣賬", "已扣款"]) {
            direction = .income
            directionAmbiguous = false
        }
        // Overnight round57：強積金供款（自願性／自僱／
        // 英文 MPF contribution deducted）係自己錢搬入
        // 退休戶口當轉賬，同僱員供款／基金認購一致；以前
        // 自願性／自僱供款當支出、英文版俾 salary 拗做
        // 收入。僱主供款存入強積金戶口照舊收入（外部俾
        // 嘅錢）；同時寫明薪金淨額／薪金已入賬嗰陣入帳
        // 係糧，唔入呢度（下面薪金覆寫處理）。權益轉移
        // 去新受託人一樣係轉賬，唔係收入。
        if (containsAny(lower, ["強積金", "mpf"])
            && containsAny(lower, ["供款", "contribution"])
            && containsAny(lower, ["已扣賬", "已扣款", "已扣除",
                                   "deducted"])
            && !containsAny(lower, ["僱主", "雇主", "employer",
                                    "薪金淨額", "淨薪"])
            && !(lower.contains("薪金")
                 && containsAny(lower, ["已入賬", "已入帳",
                                        "已存入"])))
            || (containsAny(lower, ["強積金", "mpf"])
                && containsAny(lower, ["權益轉移", "權益轉入",
                                       "轉入新受託人",
                                       "轉移至新受託人"])) {
            direction = .transfer
            directionAmbiguous = false
        }
        // Overnight round57：薪金淨額已入賬（夾強積金供款
        // 已扣除明細）入帳係糧收入，以前俾供款字眼拗做
        // 轉賬＋待確認；學生貸款已發放存入戶口（夾每月
        // 還款下月開始）一樣係錢入嚟，以前俾還款字眼拗
        // 做信用卡轉賬。按揭放款照舊入口忽略，唔入呢度。
        if (containsAny(lower, ["薪金淨額", "淨薪", "實收薪金"])
            && containsAny(lower, ["已入賬", "已入帳", "已存入"]))
            || (containsAny(lower, ["學生貸款", "student loan"])
                && containsAny(lower, ["已發放", "已存入",
                                       "已入賬", "已入帳"])) {
            direction = .income
            directionAmbiguous = false
        }
        // Overnight round57：業主扣起按金作清潔／維修費係
        // 俾出去嘅錢，以前俾上面按金已退回覆寫拗做收入
        // （訊息同時寫餘額已退回但冇金額，入帳金額係扣
        // 起嗰截）。扣除費用後餘額金額已退回嗰種入帳係
        // 退回額（金額計分處理），唔用「扣起」寫法，唔
        // 入呢度。
        if containsAny(lower, ["扣起按金", "扣起押金",
                               "沒收按金", "没收按金"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Overnight round65：平台／自由工作收入俾外賣／購物
        // 商戶種類拗做支出（Deliveroo 騎手報酬、Uber Eats
        // 送餐收入、Carousell 買家已付款、二手賣出買家已
        // 轉賬、AdSense issued、affiliate commission paid
        // into、創作激勵已發放）；平台服務費／佣金已扣除
        // 係俾出去嘅費用，唔係騎手收入。真消費（叫外賣
        // 付款成功／買嘢已扣賬）冇收入複合詞，唔入呢度。
        if containsAny(lower, ["騎手報酬", "送餐收入", "外賣員收入",
                               "送遞員收入", "司機收入", "送貨收入",
                               "買家已付款", "買家已轉賬", "買家已轉帳",
                               "創作激勵", "adsense", "affiliate commission"]),
           containsAny(lower, ["已發放", "已入賬", "已入帳", "已存入",
                               "已到賬", "已到帳", "已轉賬", "已轉帳",
                               "issued to your", "paid into your",
                               "credited"]) {
            direction = .income
            directionAmbiguous = false
        }
        if containsAny(lower, ["平台服務費", "平台佣金",
                               "自由工作平台佣金"]),
           containsAny(lower, ["已扣除", "中扣除", "扣除",
                               "已扣賬", "已扣款"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Overnight round65：慈善義賣收入／交通補助已發放
        // 係錢入嚟；教會奉獻／放生功德款／外傭人工轉賬
        // 俾外人係支出，唔係自己戶口轉賬。捐款本身照舊
        // 支出，唔入呢度重複處理。
        if containsAny(lower, ["義賣收入", "交通補助", "交通津貼"]),
           containsAny(lower, ["已存入", "已入賬", "已入帳",
                               "已發放", "已到賬", "credited"]) {
            direction = .income
            directionAmbiguous = false
        }
        if containsAny(lower, ["教會奉獻", "放生功德款", "功德款",
                               "香油錢", "外傭人工"]),
           containsAny(lower, ["已轉賬", "已轉帳", "已付款",
                               "付款成功", "已扣賬", "已扣除"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Overnight round73：小生意俾出去嘅錢俾「已轉賬成功」
        // 拗做自己戶口轉賬（供應商貨款／會計服務費／印刷費／
        // 版權授權費轉賬俾外人係支出）；員工薪金已發放至員工
        // 係僱主支出，唔係自己收薪金（薪金發放至你的戶口冇
        // 「員工薪金」複合詞，照舊收入）；客戶退款退回客戶
        // 戶口係錢出，唔係自己收到退款（退回你的戶口照舊
        // 收入）；轉贈儲值額俾朋友係禮物支出，唔係轉賬
        // （收到轉贈冇「俾」字眼，唔入呢度）。
        if containsAny(lower, ["供應商貨款", "供应商货款",
                               "會計服務費", "会计服务费",
                               "印刷費", "印刷费",
                               "版權授權費", "版权授权费"]),
           containsAny(lower, ["已轉賬", "已轉帳",
                               "轉賬成功", "轉帳成功"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if lower.contains("員工薪金") || lower.contains("员工薪金"),
           containsAny(lower, ["已發放", "發放至", "发放至"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["客戶退款", "客户退款",
                               "退回客戶戶口", "退回客户户口",
                               "退回客戶帳戶", "退回客户账户",
                               "退回客戶賬戶"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if lower.contains("轉贈") || lower.contains("转赠"),
           containsAny(lower, ["俾", "給", "给"]),
           !containsAny(lower, ["收到", "已收到"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Overnight round73：儲值卡／預付卡充值同八達通／
        // 錢包增值一樣係自己錢搬去儲值戶口（轉賬），以前
        // 俾咖啡店／超市商戶種類拗做支出，真消費嗰陣再入
        // 一次雙重計算；儲值卡消費冇充值字眼，照舊支出。
        // 銀行本票購買係錢轉做本票，唔係消費；自己外幣
        // 戶口存入由港幣戶口轉入係自己戶口之間轉賬，唔係
        // 收入（客戶款項轉入有客戶／發票字眼，唔入呢度）；
        // 匯款已成功匯出夾預計到賬以前俾到賬字眼拗做
        // 收入，匯出係轉賬（收到匯款照舊收入）。
        if containsAny(lower, ["儲值卡充值", "储值卡充值",
                               "儲值卡增值", "储值卡增值",
                               "預付卡充值", "预付卡充值"]),
           containsAny(lower, ["成功", "已扣賬", "已扣款",
                               "已付款", "已由"]) {
            direction = .transfer
            directionAmbiguous = false
        }
        if containsAny(lower, ["銀行本票", "银行本票",
                               "本票購買", "本票购买",
                               "購買本票", "购买本票"]),
           containsAny(lower, ["已扣除", "已扣賬", "已扣款",
                               "購買", "购买"]) {
            direction = .transfer
            directionAmbiguous = false
        }
        if lower.contains("戶口存入") || lower.contains("户口存入")
            || lower.contains("帳戶存入") || lower.contains("账户存入"),
           containsAny(lower, ["戶口轉入", "户口转入",
                               "帳戶轉入", "账户转入",
                               "賬戶轉入"]),
           !containsAny(lower, ["客戶", "客户", "發票",
                                "发票", "收款"]) {
            direction = .transfer
            directionAmbiguous = false
        }
        if lower.contains("匯款") || lower.contains("汇款"),
           containsAny(lower, ["已成功匯出", "已成功汇出",
                               "已匯出", "已汇出",
                               "成功匯出", "成功汇出",
                               // Overnight round73：匯款處理中
                               // 但已從戶口扣除，方向係轉賬出，
                               // 唔係消費支出。
                               "戶口扣除", "户口扣除",
                               "帳戶扣除", "账户扣除"]),
           !containsAny(lower, ["收到匯款", "收到汇款",
                                "收到海外匯款", "收到内地匯款",
                                "收到內地匯款"]) {
            direction = .transfer
            directionAmbiguous = false
        }
        // Overnight round81：分期貸款／積分里數／家庭照顧／
        // 法律俾出去同收返嚟嘅方向覆寫。逾期還款利息／按揭
        // 部分提前還款俾「還款」拗做信用卡轉賬（貸款還款跟
        // round49 係支出）；積分兌換禮品運費俾兌換字眼拗做
        // 轉賬；回贈被撤回已扣除係錢出；陪月尾款／遺產承辦
        // 費用／和解賠償轉賬俾外人係支出，唔係自己戶口轉賬
        // （收到和解賠償冇轉賬至對方，照舊收入）。
        if containsAny(lower, ["逾期還款利息", "逾期还款利息",
                               "貸款罰息", "贷款罚息",
                               "部分提前還款", "部分提前还款"]),
           containsAny(lower, ["已扣除", "已扣賬", "已扣款",
                               "扣除"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["積分兌換", "积分兑换",
                               "里數兌換", "里数兑换"]),
           containsAny(lower, ["運費", "运费", "稅費", "税费",
                               "附加費", "附加费"]),
           containsAny(lower, ["已付款", "付款成功",
                               "已扣除", "已扣賬", "已扣款"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["回贈被撤回", "回赠被撤回",
                               "獎賞被撤回", "奖赏被撤回",
                               "回贈撤回", "回赠撤回"]),
           containsAny(lower, ["已扣除", "扣除", "已扣賬",
                               "已扣款"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["陪月尾款", "陪月員", "陪月员",
                               "遺產承辦", "遗产承办",
                               "和解賠償", "和解赔偿"]),
           containsAny(lower, ["已轉賬至", "已转帐至",
                               "已轉帳至", "轉賬至對方",
                               "转帐至对方"]),
           !containsAny(lower, ["收到", "已收到"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Overnight round81：回贈／獎賞已入賬已存入係錢入
        // （超市積分兌換現金回贈俾商戶種類拗支出、簽賬獎賞
        // 存入信用卡戶口拗轉賬）；積分兌換禮券已發放係收到
        // 價值（跟 round73 禮品卡收到收入）；退款已退回你的
        // 戶口／信用卡／戶口係錢返嚟（現金券退款／里數稅費
        // 退款／積分訂單退款以前拗轉賬甚至支出；客戶退款
        // 退回客戶戶口上面 round73 已判支出，呢度只認退回
        // 自己，唔會覆寫）。
        if containsAny(lower, ["現金回贈", "现金回赠",
                               "簽賬獎賞", "签账奖赏",
                               "簽賬回贈", "签账回赠"]),
           containsAny(lower, ["已入賬", "已入帐", "已存入",
                               "已發放", "已发放"]),
           !containsAny(lower, ["被撤回", "撤回"]) {
            direction = .income
            directionAmbiguous = false
        }
        if containsAny(lower, ["積分兌換", "积分兑换"]),
           containsAny(lower, ["禮券", "礼券", "現金券",
                               "现金券"]),
           containsAny(lower, ["已發放", "已发放", "已發到",
                               "已存入", "已入賬", "已入帐"]) {
            direction = .income
            directionAmbiguous = false
        }
        if lower.contains("退款") || lower.contains("refund"),
           containsAny(lower, ["已退回你的戶口", "已退回你的户口",
                               "已退回信用卡", "已退回戶口",
                               "已退回户口", "退回你的戶口",
                               "退回你的户口"]),
           !containsAny(lower, ["客戶退款", "客户退款",
                                "退回客戶", "退回客户"]) {
            direction = .income
            directionAmbiguous = false
        }
        // Overnight round89：公用事業交通／政府學校／醫療／
        // 保險索償／退款爭議／跨境俾出去嘅方向覆寫。英文
        // tunnel toll 已扣除以前跌做轉賬（HKeToll 前綴先認到）；
        // 學費雜費／治療費轉賬至學校／治療中心係俾外人，唔係
        // 自己戶口轉賬；訂金已付款夾爽約不設退款俾「退款」
        // 拗做收入；爭議不成立暫時退款已從戶口扣除係錢出
        // （chargeback clawback，唔係轉賬）；轉賬至內地親友
        // 收款人媽媽係俾家人，唔係自己戶口轉賬（跨境匯款至
        // 內地冇親友字眼跟 round65 照轉賬）；學費已扣除夾
        // 助學金申請審批中俾申請字眼拗做收入。
        if containsAny(lower, ["tunnel toll", "toll fee",
                               "toll charge"]),
           containsAny(lower, ["deducted", "debited",
                               "has been charged", "paid"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["雜費", "杂费", "治療費", "治疗费",
                               "學費", "学费", "診金", "诊金",
                               "檢查費", "检查费"]),
           containsAny(lower, ["已轉賬至學校", "已转帐至学校",
                               "已轉帳至學校", "已轉賬至治療",
                               "已转帐至治疗", "已轉賬至診所",
                               "已轉賬至醫院", "已轉賬至幼稚園"]),
           !containsAny(lower, ["收到", "已收到", "退回"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["不設退款", "不设退款",
                               "不可退款", "no refund"]),
           containsAny(lower, ["已付款", "付款成功",
                               "已繳付", "已扣賬", "已扣除"]),
           !containsAny(lower, ["已退回", "退款已", "已存入"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["爭議不成立", "争议不成立",
                               "暫時退款", "暂时退款",
                               "chargeback reversed",
                               "provisional credit reversed"]),
           containsAny(lower, ["已從", "已从", "扣除",
                               "已扣賬", "已扣款", "reversed"]),
           !containsAny(lower, ["暫時存入", "暂时存入"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["轉賬至內地親友", "转帐至内地亲友",
                               "轉賬至親友", "转帐至亲友",
                               "轉賬俾媽媽", "转帐给妈妈",
                               "轉賬俾爸爸", "轉賬俾家人"]),
           containsAny(lower, ["已成功", "成功", "已轉賬",
                               "已转帐"]),
           !containsAny(lower, ["收到", "已收到"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["學費", "学费", "診金", "诊金",
                               "雜費", "杂费", "保費", "保费",
                               "電費", "电费", "治療費", "治疗费"]),
           containsAny(lower, ["已扣除", "已付款", "已繳付",
                               "付款成功", "已扣賬"]),
           containsAny(lower, ["申請審批中", "申请审批中",
                               "審批中", "审批中",
                               "申請處理中", "申请处理中"]),
           !containsAny(lower, ["已存入", "已入賬", "已入帐",
                                "已退回"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Overnight round97：物業／泊車充電／串流遊戲／
        // 慈善／匯款外匯／證券／補習寵物旅遊方向覆寫。
        // 租金管理費捐款轉賬至業主／管理公司／慈善機構
        // 係俾外人，唔係自己戶口轉賬；佣金已扣除係俾
        // 出去（佣金已存入先係收入，以前俾「佣金」拗做
        // 薪金收入）；英文 EV charging／parking fee 已
        // 扣除跌做轉賬；遊戲內購／里數購買已付款跌做
        // 轉賬；退款已退回原付款方式跌做轉賬；匯款
        // 手續費已扣除跌做轉賬；電匯學費已成功匯出／
        // 跨境匯款至外地收款人已收到跟 round65 匯出
        // 設計係轉賬（以前俾學費拗支出／收款人已收到
        // 拗收入）。
        if containsAny(lower, ["租金", "管理費", "管理费",
                               "捐款", "律師費", "律师费",
                               "補習", "补习", "學費", "学费",
                               "雜費", "杂费", "治療費", "治疗费"]),
           containsAny(lower, ["已轉賬至業主", "已转帐至业主",
                               "已轉賬至管理公司",
                               "已轉賬至慈善", "已转帐至慈善",
                               "已轉賬至律師", "已转帐至律师",
                               "已轉賬至補習", "已转帐至补习",
                               "已轉賬至獸醫", "已转帐至兽医",
                               "已轉賬至學校", "已转帐至学校"]),
           !containsAny(lower, ["收到", "已收到", "退回",
                                "已存入"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["佣金", "commission"]),
           containsAny(lower, ["已扣除", "已扣賬", "已扣帐",
                               "已付款", "付款成功",
                               "deducted", "debited"]),
           !containsAny(lower, ["已存入", "已入賬", "已入帐",
                                "收到", "已收到", "已發放",
                                "已发放", "credited"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["ev charging", "charging fee",
                               "parking fee"]),
           containsAny(lower, ["deducted", "debited", "paid",
                               "charged"]),
           !containsAny(lower, ["will be", "tomorrow",
                                "next month"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["遊戲內購", "游戏内购", "內購",
                               "内购", "in-game purchase",
                               "里數購買", "里数购买",
                               "購買里數", "购买里数"]),
           containsAny(lower, ["已付款", "付款成功", "已扣除",
                               "已扣賬", "charged", "paid"]),
           !containsAny(lower, ["退款", "已退回", "refund"]) {
            direction = .expense
            directionAmbiguous = false
        }
        if containsAny(lower, ["退款", "refund"]),
           containsAny(lower, ["已退回原", "退回原付款",
                               "已退回你的", "已退回信用卡",
                               "refunded to your",
                               "refund credited"]),
           !containsAny(lower, ["向客戶", "向客户", "退回客戶",
                                "退回客户", "不設退款",
                                "不设退款", "新股", "認購",
                                "认购", "股票", "基金"]) {
            direction = .income
            directionAmbiguous = false
        }
        // Overnight round97 probe：新股認購退款係投資
        // 本金退回（r65 IV21 設計轉賬），唔係收入；
        // 「認購退款」寫法以前俾泛退款邏輯拗做收入。
        if containsAny(lower, ["新股", "認購退款", "认购退款",
                               "ipo refund"]),
           containsAny(lower, ["退款", "已退回", "退回",
                               "refund"]) {
            direction = .transfer
            directionAmbiguous = false
        }
        if containsAny(lower, ["匯款", "汇款", "電匯", "电汇",
                               "remittance"]),
           containsAny(lower, ["已成功匯出", "已成功汇出",
                               "已匯出", "已汇出",
                               "跨境匯款至", "跨境汇款至",
                               "電匯至", "电汇至",
                               "sent successfully"]),
           !containsAny(lower, ["收到匯款", "收到汇款",
                                "已收到匯款", "匯款退回",
                                "汇款退回", "已存入",
                                "credited to your"]) {
            direction = .transfer
            directionAmbiguous = false
        }
        if containsAny(lower, ["手續費", "手续费", "代理費",
                               "代理费"]),
           containsAny(lower, ["已扣除", "已扣賬", "已扣帐",
                               "已從戶口扣除", "已从户口扣除"]),
           !containsAny(lower, ["已存入", "已退回", "收到",
                                "已收到"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Parser round9：PPS／EPS／ATM 繳費渠道完成
        // 訊息係支出（繳費靈交電費、EPS 碌卡買嘢、
        // 櫃員機交水費），唔好跌做轉賬／待確認；還款
        // 增值轉賬、退款收入、八達通增值唔入呢度，
        // 照跟上面種類覆寫。
        if isBillPaymentChannelCompleted(lower),
           !isRepaymentOrTopUp, !octopusTopUp,
           creditCard != .repayment,
           creditCard != .cashAdvance,
           eWallet != .topUp, eWallet != .withdraw,
           !containsAny(lower, ["退款", "退回", "refund",
                                "credited", "已入賬",
                                "已入帳"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Parser round9：CR／DR 後綴同括號退款方向
        // 提示係結單寫法，覆寫收入／支出判斷；肯定
        // 轉賬（還款／增值／FPS 俾人）唔覆寫，DR 係
        // 戶口扣賬唔代表係消費支出。
        if let hint = best.directionHint,
           direction != .transfer || directionAmbiguous {
            direction = hint
            directionAmbiguous = false
        }
        // Round54：積分／里數／優惠券兌換機票酒店唔
        // 係現金支出——機票入咗支出方向詞表之後，
        // 「以積分兌換 HKD 100 機票」會俾最近方向
        // 詞判支出，同之後真金白銀買機票雙重計算；
        // 冇明確付款字眼嗰陣拗返轉賬＋待確認（跟
        // Round3 既有規格）。
        if containsAny(lower, ["積分兌換", "里數兌換",
                               "優惠券兌換", "禮券兌換"]),
           containsAny(lower, travelExpenseKeywords),
           !containsAny(lower, ["已付款", "付款成功",
                                "已成功付款", "已扣除",
                                "已扣賬", "已扣款",
                                // Overnight round81：兌換取消退款已退回係錢返嚟，唔係兌換購物。
                                "已退回", "退款"]) {
            direction = .transfer
            directionAmbiguous = true
        }
        // Round55：積分兌換訂閱同機票一樣唔係現金支
        // 出，冇明確付款字眼拗返轉賬＋待確認，唔同
        // 之後真金白銀續訂雙重計算。
        if containsAny(lower, ["積分兌換", "里數兌換",
                               "優惠券兌換", "禮券兌換"]),
           containsAny(lower, subscriptionExpenseKeywords),
           !containsAny(lower, ["已付款", "付款成功",
                                "已成功付款", "已扣除",
                                "已扣賬", "已扣款",
                                // Overnight round81：兌換取消退款已退回係錢返嚟，唔係兌換購物。
                                "已退回", "退款"]) {
            direction = .transfer
            directionAmbiguous = true
        }
        // Round56：積分兌換租金同訂閱一樣唔係現金支
        // 出，冇明確付款字眼拗返轉賬＋待確認，唔同之
        // 後真金白銀交租雙重計算。
        if containsAny(lower, ["積分兌換", "里數兌換",
                               "優惠券兌換", "禮券兌換"]),
           containsAny(lower, rentExpenseKeywords),
           !containsAny(lower, ["已付款", "付款成功",
                                "已成功付款", "已扣除",
                                "已扣賬", "已扣款",
                                // Overnight round81：兌換取消退款已退回係錢返嚟，唔係兌換購物。
                                "已退回", "退款"]) {
            direction = .transfer
            directionAmbiguous = true
        }
        // Round57：積分兌換薪金同租金一樣唔係現金收
        // 入，冇明確付款字眼拗返轉賬＋待確認，唔同
        // 之後真出糧雙重計算。
        if containsAny(lower, ["積分兌換", "里數兌換",
                               "優惠券兌換", "禮券兌換"]),
           containsAny(lower, salaryIncomeKeywords
               + ["薪金", "工資", "花紅", "出糧"]),
           !containsAny(lower, ["已付款", "付款成功",
                                "已成功付款", "已扣除",
                                "已扣賬", "已扣款",
                                // Overnight round81：兌換取消退款已退回係錢返嚟，唔係兌換購物。
                                "已退回", "退款"]) {
            direction = .transfer
            directionAmbiguous = true
        }
        // Overnight round41：里數／積分兌換機票嘅稅費附加費
        // 係真金白銀俾嘅現金（「里數兌換機票稅費 HKD 890
        // 已扣除」），唔係積分兌換本身；travelKind 排除兌換、
        // 最近方向詞又打和，以前跌做轉賬＋待確認。明講稅費
        // ＋已扣除／已付款先拗做支出，純積分兌換照舊轉賬。
        if containsAny(lower, ["積分兌換", "里數兌換",
                               "優惠券兌換", "禮券兌換"]),
           containsAny(lower, ["稅費", "稅款", "附加費",
                               "機場稅", "燃油附加費"]),
           containsAny(lower, ["已扣除", "已付款", "付款成功",
                               "已成功付款", "已扣賬", "已扣款"]),
           // Overnight round81：稅費退款已退回係錢返嚟，
           // 唔係俾稅費支出。
           !containsAny(lower, ["退款", "已退回"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // Overnight round65：積分兌換扣減購物金額＋實付
        // 現金嗰截係真支出（入帳金額計分已揀實付額），
        // 唔係純積分兌換轉賬。冇實付字眼照舊轉賬待確認。
        if containsAny(lower, ["積分兌換", "里數兌換",
                               "優惠券兌換", "禮券兌換"]),
           lower.contains("實付"),
           !containsAny(lower, ["退款", "已退回"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // CI 修復（方向守衛）：最近方向詞明確係支出（唔係打和）、
        // 而且遠處真係有收入詞嗰陣，分類覆寫唔可以淨係因為全句
        // 某處有「退款／回贈」就拗做收入——例如「已收到退款通知
        // …於百佳消費 HKD 100」金額貼住「消費」（距離 1），退款
        // 喺遠處（距離 15），係支出唔係收入。真收入覆寫（薪金／
        // 賠償／收租／退款簡寫等）收入詞都貼住金額，最近判斷會係
        // 收入或者打和，唔入呢度；成句完全冇收入詞、靠簡寫種類
        // 判收入嘅（例如裸「消費券」類複合詞入面嘅「消費」貼住
        // 金額）亦唔入呢度，唔好拗走簡寫收入；「客戶已付款」係
        // 支出詞貼金額但真係收入嘅寫法，明確豁免。
        // GH333：best.directionHint（括號退款／CR 後綴）
        // 係貼住金額嘅明確方向證據，唔俾呢度拗走——
        // 「Refund credited, merchant: ParknShop (59.00)」
        // 最近支出詞係商戶名入面嘅買餸關鍵字，唔係真支出
        // 證據，括號退款照舊收入。
        if direction == .income, !nearestAmbiguous,
           nearestDirection == .expense,
           nearestIncomeDistance != nil,
           best.directionHint == nil,
           !containsAny(lower, ["客戶已付款", "客人已付款",
                                "客戶付款成功", "客人付款成功"]),
           // Overnight round81：退款明講已退回自己戶口／
           // 信用卡係錢返嚟，唔俾最近支出詞（稅費／機票）
           // 拗做支出（里數兌換稅費退款已退回信用卡）。
           !(lower.contains("退款")
             && containsAny(lower, ["已退回你的戶口",
                                    "已退回信用卡",
                                    "已退回戶口", "已退回户口"])) {
            direction = .expense
            directionAmbiguous = false
        }
        // CI 修復：已知消費商戶已完成簽賬／付款、訊息只係提
        // 「可享／已享／可獲／將獲／賺取」回贈優惠（未入賬）嗰
        // 陣，金額係俾出去嗰筆，唔係回贈收入——例如「於 Keeta
        // 簽賬 HKD 110，可享現金回贈」（最近詞打和，上面守衛唔
        // 入，要靠呢度）。真回贈入賬有入賬／收到字眼，唔入呢度。
        if direction == .income,
           // Round66 Mox regression：未知商戶但明講「已在
           // <商戶>消費…可獲 CashBack」一樣係支出，唔好
           // 因為商戶唔喺已知表就俾回贈字眼判收入。
           isFoodDeliveryMerchant || knownExpenseMerchant
            || containsAny(lower, ["已在", "已於", "你已在",
                                   "閣下已於", "交易已完成"]),
           containsAny(lower, ["可享", "已享", "可獲", "將獲",
                               "賺取", "賺得"]),
           containsAny(lower, ["簽賬", "簽帳", "付款成功",
                               "已付款", "消費", "已扣賬"]),
           !containsAny(lower, ["已入賬", "已入帳", "入賬", "入帳",
                                "收到", "退款", "退回", "credited"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // CI355：便利店代繳／生活服務／街坊維修退款係
        // 收入跟返原分類，唔俾「代繳／維修」轉賬字眼
        // 拗做轉賬（便利店代繳電費退款／手機維修退款）。
        if (conveniencePharmacyCategory(
                merchantLower: merchantLower, in: lower) != nil
            || lifeServiceCategory(
                merchantLower: merchantLower, in: lower) != nil
            || dailyRepairCategory(
                merchantLower: merchantLower, in: lower) != nil),
           containsAny(lower, ["退款", "退回", "refund"]),
           !containsAny(lower, ["退款費", "退貨費"]) {
            direction = .income
            directionAmbiguous = false
        }
        // CI355：BNPL 分期還款真扣賬係支出（Atome已批
        // 核後首期還款已扣賬），唔係信用卡還款轉賬；
        // 批核通知本身喺入口已忽略。
        if containsAny(lower, ["atome", "klarna", "afterpay",
                               "clearpay", "paylater",
                               "pay later", "先買後付",
                               "先享後付", "bnpl", "hoolah"]),
           containsAny(lower, ["還款", "分期", "instalment",
                               "installment", "repayment"]),
           containsAny(lower, ["已扣賬", "已扣款", "扣賬成功",
                               "還款成功", "已還款",
                               "付款成功", "已付款"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // CI355：按金已退回係真收入（酒店按金已退回），
        // 唔俾酒店／按金支出字眼拗做支出。
        if containsAny(lower, ["按金已退回", "已退按金",
                               "退按金成功", "按金退回成功"]) {
            direction = .income
            directionAmbiguous = false
        }
        // Overnight round30：銀行／公用事業／稅務方向覆寫。
        // (1) 費用已扣除／自動轉賬扣款係支出，唔好因為商戶
        // 未知跌做轉賬待確認（「自動轉賬扣款 HKD 1,250
        // （管理費）」「戶口服務月費 HKD 60 已扣除」「逾期
        // 稅款附加費 HKD 1,243 已扣除」）；信用卡還款／增值
        // 已扣除照舊轉賬，唔入呢度。
        if direction != .income,
           containsAny(lower, ["已扣除", "自動轉賬扣款",
                               "自動扣款", "已自動扣除"]),
           containsAny(lower, ["月費", "附加費", "服務費",
                               "管理費", "保費", "電費",
                               "水費", "煤氣費", "寬頻費",
                               "電話費", "稅款", "差餉",
                               "地租", "年費", "手續費"]),
           !containsAny(lower, ["還款", "增值", "充值",
                                "退款", "退回"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // (1b) 八達通扣款係車費支出，唔係增值轉賬（「八達通
        // 扣款 HK$0.50（轉乘優惠後）」「八達通扣款 HK$12.50，
        // 餘額 HK$-5，請盡快增值」以前跌做轉賬待確認）。
        if lower.contains("八達通"), lower.contains("扣款"),
           !containsAny(lower, ["增值成功", "已增值",
                                "自動增值成功"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // (2) 轉賬俾人（唔係俾你／俾自己戶口）係支出；
        // 以前淨係轉數快／PayMe 寫法認到，銀行通用「你已
        // 轉賬 HKD 800 俾阿強」跌做轉賬待確認。「你已俾
        // HK$75 阿May」分賬寫法一樣係支出。
        if direction != .income,
           (containsAny(lower, ["轉賬", "轉帳"])
            && containsAny(lower, ["俾", "畀", "予"]))
            || containsAny(lower, ["你已俾", "你已畀"]),
           !containsAny(lower, ["俾你", "畀你", "予你",
                                "已俾你", "已畀你",
                                "俾自己", "自己戶口",
                                "本人戶口", "已存入", "收到"]) {
            direction = .expense
            directionAmbiguous = false
        }
        // (3) 轉賬至你的戶口係收入（唔係自己轉俾自己嗰種
        // 「你已轉賬…至你的戶口」）；以前「轉賬 HKD 1,500
        // 至你的戶口已完成」跌做轉賬待確認。
        if direction != .expense || directionAmbiguous,
           containsAny(lower, ["轉賬", "轉帳", "匯款"]),
           containsAny(lower, ["至你的戶口", "至閣下戶口",
                               "入你的戶口", "to your account"]),
           !containsAny(lower, ["你已轉賬", "你已轉帳",
                                "俾自己", "自己戶口"]) {
            direction = .income
            directionAmbiguous = false
        }
        // (4) 稅務局／差餉「payment received」係稅局收到
        // 你嘅錢，唔係你收到錢（「Salaries tax HKD 31,520
        // payment received」以前跌做轉賬待確認）。
        if containsAny(lower, ["薪俸稅", "salaries tax",
                               "稅務局", "inland revenue",
                               "差餉", "rates"]),
           lower.contains("payment received") {
            direction = .expense
            directionAmbiguous = false
        }
        if directionAmbiguous {
            reviewReasons.append(AppLanguage.text("唔肯定係支出定收入", "Unsure whether this is spending or income"))
        }
        if isRepaymentOrTopUp && direction == .transfer {
            reviewReasons.append(AppLanguage.text("還款／增值可能係轉帳，唔係真支出", "Repayment / top-up may be a transfer, not real spending"))
        }

        // 6. 分類。外賣平台支出固定餐飲，唔俾訊息入面其他字眼搶分類。
        if merchant == unknownMerchant {
            reviewReasons.append(AppLanguage.text("搵唔到商戶名稱", "Merchant name not found"))
        } else if isUnrecognisedVerbMerchant(merchant: merchant, lower: lower) {
            // GH333：Received from／Sent to／Paid to 抽到
            // 未認得嘅人名／公司名（CHAN TAI MAN／
            // CITYBASE）保留商戶名俾用戶核對，但唔好靜靜
            // 雞自動入帳——同未知商戶一樣標待確認。已知
            // 商戶（paid to HKBN）唔入呢度，照舊唔使核對。
            reviewReasons.append(AppLanguage.text("商戶名稱未認得，請核對", "Merchant name not recognised — please check"))
        } else if direction == .income,
                  ["薪金", "工資", "出糧", "月薪", "基本薪金", "薪金收入",
                   "花紅", "雙糧", "獎金", "薪酬", "底薪"]
                    .contains(merchant),
                  !containsAny(lower, ["僱主：", "僱主:", "employer:"]) {
            // CI 修復：Round57 將裸「薪金」等加入 knownMerchants
            // 之後，「戶口已存入薪金」抽到商戶名「薪金」就唔再
            // 待確認；但嗰啲係泛稱唔係僱主名，冇僱主標籤嗰陣
            // 照舊標待確認（跟 testIncomeSalary 原規格）。
            reviewReasons.append(AppLanguage.text("冇僱主／商戶名稱，請核對", "No employer / merchant name — please check"))
        }
        var category = classify(merchant: merchant, messageLower: lower)
        // Round21：方向定咗先再拗分類——設計費／尾款／訂金入賬係
        // 自由工作收入（歸薪金），唔係雜費；平台抽佣扣賬係營運開支
        // （歸雜費），唔俾外賣平台商戶名搶做餐飲。退款唔拗，
        // 跟返原本開支分類（同「學費退款歸教育」慣例）。
        if direction == .income,
           containsAny(lower, freelancerIncomeKeywords + freelancerFeeKeywords),
           !containsAny(lower, ["退款", "refund"]) {
            category = .salary
        } else if direction == .expense,
                  containsAny(lower, gigBusinessExpenseKeywords),
                  isFoodDeliveryMerchant || merchant == unknownMerchant
                    || containsAny(merchantLower, gigBusinessExpenseKeywords) {
            // 商戶名優先過全文：惠康買包裝物料照歸超市，唔俾
            // 全文嘅營運開支字眼搶走（跟 Round18／19／20 慣例）。
            category = .misc
        } else if isFoodDeliveryMerchant && direction == .expense {
            category = .dining
        }
        if octopusTopUp {
            category = .transport
        }
        // Round24：投資交易分類固定「其他」，唔俾商戶名／全文
        // 其他關鍵字搶走（證券佣金唔係薪金、股票印花稅唔係家居）。
        if investment != nil {
            category = .other
        }
        // Round25：婚禮交易分類固定「社交」，唔俾酒樓商戶名
        // （餐飲）、訂金／尾款／攝影費（雜費／薪金）、化妝
        // （美容）、婚車（交通）搶走。零售商戶優先同週年紀念
        // 排除喺 weddingKind 入面處理。
        if wedding != nil {
            category = .social
        }
        // Round26：育兒分類按性質分（消耗品超市、產檢兒科
        // 醫療、託嬰教育、陪月家居、滿月社交、用品購物），
        // 唔俾酒樓商戶名（百日宴）、保險商戶名（嬰兒醫療
        // 保險）、訂金自由工作字眼搶走。零售商戶優先同
        // 供應商收入排除喺 babyKind 入面處理。
        if baby != nil,
           let babyCat = babyCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = babyCat
        }

        // Round27：裝修分類按性質分（工程服務家居水電、
        // 傢俬建材購物、津貼資助薪金），唔俾設計費雜費／
        // 訂金尾款自由工作字眼搶走。零售商戶優先同供應商
        // 收入排除喺 renovationKind 入面處理。
        if renovation != nil,
           let renovationCat = renovationCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = renovationCat
        }

        // Round28：退休分類按性質分（退休金／年金派發
        // 薪金、安老按揭月入／提取供款保費其他、歡送宴
        // 社交），唔俾保費家居保險、安老按揭家居按揭、
        // 酒樓商戶名餐飲搶走。零售商戶優先同供應商收入
        // 排除喺 retirementKind 入面處理。
        if retirement != nil,
           let retirementCat = retirementCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = retirementCat
        }

        // Round29：緊急基金分類按性質分（存入提取利息其他、
        // 緊急援助金薪金、捐款雜費），唔俾「基金」投資預檢／
        // 保費家居搶走。零售商戶優先同緊急維修／醫療排除
        // 喺 emergencyFundKind 入面處理。
        if emergencyFund != nil,
           let emergencyCat = emergencyFundCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = emergencyCat
        }

        // Round30：債務分類按性質分（還卡數／貸款供款／
        // 財務費用其他、學生貸款還款教育），唔俾「利息」
        // 收入、保險家居、稅務字眼搶走。零售商戶優先同
        // 按揭／裝修／車貸排除喺 debtKind 入面處理。
        // GH341：信用卡還款順帶提主題開支（婚宴訂金／嬰兒
        // 車／裝修訂金／退休金／緊急援助金）嗰陣，方向係
        // 轉賬但分類跟返主題（Round25–29 規格），唔俾還
        // 卡數「其他」蓋走上面啱啱定好嘅主題分類；冇主題
        // 嘅還卡數照舊其他。貸款供款／財務費用唔入守衛。
        let repaymentTopicCategory = wedding != nil || baby != nil
            || renovation != nil || retirement != nil
            || emergencyFund != nil
        if debt != nil,
           !(repaymentTopicCategory
             && (debt == .cardTransfer || debt == .balanceTransfer)),
           let debtCat = debtCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = debtCat
        }

        // Round31：慈善分類固定「雜費」（跟種子／CSV 慣例），
        // 唔俾機構名入面嘅醫院／學校／基金字眼搶走；機構
        // 醫療／學費排除喺 charityKind 入面處理。
        if charity != nil {
            category = .misc
        }

        // Round32：副業分類按方向分（收入薪金、入貨檔租
        // 雜費），唔俾補習教育／寵物雜費／YouTube 訂閱／
        // 相機購物／Carousell 購物商戶名搶走；零售商戶
        // 優先同慈善義賣／投資賣出排除喺 sideHustleKind。
        if let sideHustle = sideHustle {
            category = sideHustle == .income ? .salary : .misc
        }

        // Round33：搬屋分類固定「家居水電」（搬運／迷你倉／
        // 按金／交吉清潔／棄置傢俬一律家居，按金退回跟返
        // 開支分類），唔俾傢俬購物／寬頻訂閱／佣金薪金搶走；
        // 零售商戶優先同津貼／酒店按金排除喺 movingKind。
        if moving != nil {
            category = .home
        }

        // Round34：移民分類固定「雜費」（簽證／護照／公證／
        // 移民體檢／良民證一律雜費，退款跟返開支分類），
        // 唔俾體檢醫療／顧問費薪金／保險家居搶走；零售
        // 商戶優先同津貼／雅思／強積金排除喺 immigrationKind。
        if immigration != nil {
            category = .misc
        }

        // Round35：護老分類固定「醫療」（院舍／社區照顧／
        // 暫託／認知障礙／輔具一律醫療，按金退回跟返開支
        // 分類），唔俾按金搬屋家居、機構名慈善雜費、扶手
        // 安裝裝修家居搶走；零售商戶優先同津貼／捐款／
        // 外傭排除喺 elderlyCareKind。
        if elderlyCare != nil {
            category = .medical
        }

        // Round36：外傭分類固定「家居水電」（月薪／膳食
        // 津貼／中介費／保險／簽證費／機票／驗身／長期
        // 服務金一律家居，退款跟返開支分類），唔俾月薪
        // 津貼薪金、簽證費移民雜費、驗身醫療、機票交通
        // 搶走；零售商戶優先同捐款／陪月排除喺
        // domesticHelperKind。
        if domesticHelper != nil {
            category = .home
        }

        // Round37：學校分類按方向分（雜費／債券／提名權／
        // 家教會／訂飯／暑期班同退款一律教育，學生津貼／
        // 持續進修基金資助一律薪金），唔俾債券投資其他、
        // 牙科醫療、保險家居、按金搬屋家居搶走；零售
        // 商戶優先同捐款／學校薪金／飯堂排除喺
        // schoolKind。
        if let school = school {
            category = school == .allowance ? .salary : .education
        }

        // Round38：喪禮分類按方向分（殯儀費／龕位／墓地／
        // 花圈帛金同收到帛金／退款一律社交，殮葬費津貼
        // 一律薪金），唔俾管理費家居、年費訂閱、酒樓
        // 餐飲、訂金雜費搶走；零售商戶優先同捐款／寵物
        // 火化／人壽保險排除喺 funeralKind。
        if let funeral = funeral {
            category = funeral == .allowance ? .salary : .social
        }

        // Round39：法律分類固定「其他」（律師費／訴訟費／
        // 法庭罰款／調解仲裁同賠償金／和解金／退款一律
        // 其他，跟律師費／離婚律師費／遺囑律師費既有慣
        // 例），唔俾顧問費薪金／雜費、年費訂閱、保險家
        // 居搶走；零售商戶優先同買樓／移民／證婚／公證
        // 排除喺 legalKind。律師薪金唔入 legalKind，照
        // 歸薪金。
        if legal != nil {
            category = .other
        }

        // Round40：保險分類按性質分（一般／人壽／儲蓄／
        // 旅遊／意外／責任／家居火險家居水電、醫療危疾
        // 自願醫保醫療、車保交通、寵物雜費、學生教育、
        // 移民雜費、婚禮社交、年金 QDAP 其他），唔俾保
        // 險公司商戶名家居、派息投資其他、訂金雜費搶
        // 走；零售商戶優先同強積金／投資／課程排除喺
        // insuranceKind。保險代理佣金唔入 insuranceKind，
        // 照歸薪金。
        if insurance != nil,
           let insuranceCat = insuranceCategory(
               in: merchantLower + " " + lower) {
            category = insuranceCat
        } else if domesticHelper == nil,
                   containsAny(lower, insuranceSalaryKeywords) {
            // 保險經紀佣金含「經紀佣金」投資費用字眼，
            // 上面投資覆寫會判其他；代理佣金係薪金收入，
            // 喺度拗返轉頭。
            category = .salary
        }

        // Round41：健身分類按性質分（健身／瑜伽／普拉提／
        // 私人教練／康文署場地／賽事報名娛樂、用品購物、
        // 教練課程教育、運動治療醫療），唔俾美容瘦身／
        // 課程教育／用品購物商戶名搶走；零售商戶優先同兒
        // 童班／保險／津貼排除喺 fitnessKind。教練收入唔
        // 入 fitnessKind，照歸薪金。
        if fitness != nil, !octopusTopUp,
           let fitnessCat = fitnessCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = fitnessCat
        } else if domesticHelper == nil,
                   containsAny(lower, fitnessSalaryKeywords) {
            category = .salary
        }

        // Round42：興趣分類按性質分（工作坊堂費營地門
        // 票體驗娛樂、樂器用品器材同琴行戶外品牌購物、
        // 導師認證課程教育），唔俾咖啡餐飲／課程教育／
        // 用品購物商戶名搶走；零售商戶優先同兒童班／婚
        // 禮攝影／手作副業排除喺 hobbyKind。導師收入唔
        // 入 hobbyKind，照歸薪金。
        if hobby != nil, !octopusTopUp,
           let hobbyCat = hobbyCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = hobbyCat
        } else if domesticHelper == nil,
                   containsAny(lower, hobbySalaryKeywords) {
            category = .salary
        }

        // Round43：餐飲分類按性質分（茶餐廳大排檔點心
        // 糖水火鍋壽司咖啡手搖外賣到會餐券一律餐飲、買
        // 餸食材超市、廚具餐具咖啡豆茶葉酒舖購物、烹飪
        // 班廚藝課程教育、壽宴生日宴社交、餐廳入貨租金
        // 人工牌照雜費），唔俾超市便利店零售商戶名／課
        // 程教育／用品購物字眼搶走；零售商戶優先同婚宴
        // 學校外傭寵物工作坊排除喺 diningKind。廚師收
        // 入餐飲津貼唔入 diningKind，照歸薪金。
        if dining != nil, !octopusTopUp,
           let diningCat = diningCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = diningCat
        } else if domesticHelper == nil,
                   containsAny(lower, diningSalaryKeywords) {
            category = .salary
        }

        // Round44：買餸分類按性質分（超市街市菜檔雜貨
        // 日用品一律超市、超市入貨街市檔租租金人工牌照
        // 雜費），唔俾餐飲／便利店／購物零售商戶名搶
        // 走；零售商戶優先同寵物營養奶粉生果金外傭學校
        // 排除喺 groceryKind。超市收入買餸津貼唔入
        // groceryKind，照歸薪金。
        if grocery != nil, !octopusTopUp,
           let groceryCat = groceryCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = groceryCat
        } else if domesticHelper == nil,
                   containsAny(lower, grocerySalaryKeywords) {
            category = .salary
        }

        // Round45：交通分類按性質分（港鐵巴士小巴電車
        // 渡輪的士車費月票一律交通、的士車租車隊租金人
        // 工雜費），唔俾餐飲／超市／購物零售商戶名搶
        // 走；零售商戶優先同婚車校巴外傭寵物機票排除喺
        // transportKind。交通補貼司機收入唔入
        // transportKind，照歸薪金；八達通增值照舊交通
        // 轉賬，唔俾呢度改方向分類。
        if transport != nil, !octopusTopUp,
           let transportCat = transportCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = transportCat
        } else if domesticHelper == nil,
                   containsAny(lower, transportSalaryKeywords) {
            category = .salary
        }

        // Round46：水電煤寬頻電話分類按性質分（中電港
        // 燈煤氣水務寬頻電話一律家居水電、商舖水電電
        // 訊公司租金人工雜費），唔俾餐飲／超市／購物
        // 零售商戶名搶走；零售商戶優先同充電上網費津
        // 貼外傭裝修排除喺 utilitiesKind。電費補貼員
        // 工薪金唔入 utilitiesKind，照歸薪金。
        if utilities != nil, !octopusTopUp,
           let utilitiesCat = utilitiesCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = utilitiesCat
        } else if domesticHelper == nil,
                   containsAny(lower, utilitiesSalaryKeywords) {
            category = .salary
        }

        // Round47：購物分類按性質分（百貨商場網購電器
        // 傢俬購物、買衫衫褲鞋襪手袋服飾、化妝品護膚
        // 品香水美容、零售租金人工雜費），唔俾餐飲／
        // 超市／交通／水電零售商戶名搶走；零售商戶優
        // 先同餐飲買餸交通水電健身醫療育兒裝修排除喺
        // shoppingKind。購物津貼售貨員薪金唔入
        // shoppingKind，照歸薪金。
        if shopping != nil, !octopusTopUp,
           let shoppingCat = shoppingCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = shoppingCat
        } else if domesticHelper == nil,
                   containsAny(lower, shoppingSalaryKeywords) {
            category = .salary
        }

        // Round48：娛樂分類按性質分（戲院演唱會主
        // 題公園 KTV 機舖課金投注娛樂、串流影視音
        // 樂訂閱、周邊紀念品實體遊戲購物、娛樂場所
        // 租金人工雜費），唔俾餐飲／超市／交通／水
        // 電／購物零售商戶名搶走；零售商戶優先同餐
        // 飲買餸交通水電健身興趣醫療育兒學校排除喺
        // entertainmentKind。娛樂津貼售票員薪金唔
        // 入 entertainmentKind，照歸薪金。
        if entertainment != nil, !octopusTopUp,
           let entertainmentCat = entertainmentCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = entertainmentCat
        } else if domesticHelper == nil,
                   containsAny(lower, entertainmentSalaryKeywords) {
            category = .salary
        }

        // Round49：美容分類按性質分（美容院髮廊美甲
        // facial 脫毛醫美化妝品一律美容、美容院髮廊
        // 租金人工雜費），唔俾餐飲／超市／購物零售
        // 商戶名搶走；零售商戶優先同寵物汽車婚禮喪
        // 禮醫療學校排除喺 beautyKind。美容津貼美
        // 容師薪金唔入 beautyKind，照歸薪金。
        if beauty != nil, !octopusTopUp,
           let beautyCat = beautyCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = beautyCat
        } else if domesticHelper == nil,
                   containsAny(lower, beautySalaryKeywords) {
            category = .salary
        }

        // Round50：醫療分類按性質分（醫院診所藥房
        // 睇醫生診金藥費牙醫中醫體檢疫苗一律醫療、
        // 診所醫院藥房租金人工雜費），唔俾餐飲／超
        // 市／購物零售商戶名搶走；零售商戶優先同寵
        // 物保險學校外傭育兒美容排除喺
        // medicalKind。醫療津貼醫生護士薪金唔入
        // medicalKind，照歸薪金。
        if medical != nil, !octopusTopUp,
           let medicalCat = medicalCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = medicalCat
        } else if domesticHelper == nil,
                   containsAny(lower, medicalSalaryKeywords) {
            category = .salary
        }

        // Round51：寵物分類按性質分（寵物毛孩貓糧
        // 獸醫寵物美容寄宿一律雜費、寵物店獸醫診所
        // 租金人工都係雜費），唔俾餐飲咖啡店／超市
        // ／購物零售商戶名搶走；零售商戶優先同保險
        // 學校外傭移民排除喺 petKind。寵物津貼獸醫
        // 薪金唔入 petKind，照歸薪金。
        if pet != nil, !octopusTopUp,
           let petCat = petCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = petCat
        } else if domesticHelper == nil,
                   containsAny(lower, petSalaryKeywords) {
            category = .salary
        }

        // Round52：社交分類按性質分（利是紅包人情
        // 費聚會聚餐派對送禮夾錢團年飯一律社交、派
        // 對場地聚會場地租金人工雜費），唔俾餐飲酒
        // 樓／超市／購物零售商戶名搶走；零售商戶優
        // 先同婚禮喪禮外傭校友會排除喺 socialKind。
        // 社交津貼開工利是唔入 socialKind，照歸薪金。
        if social != nil, !octopusTopUp,
           let socialCat = socialCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = socialCat
        } else if domesticHelper == nil,
                   containsAny(lower, socialSalaryKeywords) {
            category = .salary
        }

        // Round53：教育分類按性質分（教育開支網課
        // 培訓進修語言專業考試教材講座一律教育、培
        // 訓教育中心租金人工企業員工培訓雜費），唔
        // 俾餐飲酒樓／超市／購物零售商戶名搶走；零
        // 售商戶優先同學校工作坊外傭託嬰捐款排除喺
        // educationKind。教育津貼培訓資助講師收入
        // 唔入 educationKind，照歸薪金。
        if education != nil, !octopusTopUp,
           let educationCat = educationCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = educationCat
        } else if domesticHelper == nil,
                   containsAny(lower, educationSalaryKeywords) {
            category = .salary
        }

        // Round54：旅行分類按性質分（機票航班航空
        // 公司高鐵船票交通、旅行開支酒店民宿旅行團
        // 景點郵輪娛樂、旅行社酒店航空公司租金人工
        // 同企業出差雜費），唔俾餐飲酒樓／超市／購
        // 物零售商戶名搶走；零售商戶優先同旅遊保險
        // 學校旅行蜜月寵物酒店排除喺 travelKind。
        // 旅遊津貼出差津貼導遊收入唔入
        // travelKind，照歸薪金。
        if travel != nil, !octopusTopUp,
           let travelCat = travelCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = travelCat
        } else if domesticHelper == nil,
                   containsAny(lower, travelSalaryKeywords) {
            category = .salary
        }
        // Round55：訂閱分類按性質分（訂閱費串流影視
        // 音樂雲端軟件 AI 遊戲報紙雜誌一律訂閱、訂閱
        // 平台租金人工雜費），唔俾餐飲酒樓／超市／
        // 購物零售商戶名搶走；零售商戶優先同健身會
        // 籍寬頻電話超市會員月捐認購排除喺
        // subscriptionKind。訂閱津貼平台工資唔入
        // subscriptionKind，照歸薪金。
        if subscription != nil, !octopusTopUp,
           let subscriptionCat = subscriptionCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = subscriptionCat
        } else if domesticHelper == nil,
                   containsAny(lower, subscriptionSalaryKeywords) {
            category = .salary
        }
        // Round56：租金分類按性質分（住宅租金交租公
        // 屋劏房一律家居水電、寫字樓商用租金雜費、租
        // 金退款收租跟返家居），唔俾餐飲酒樓／超市／
        // 購物零售商戶名搶走；零售商戶優先同供樓按金
        // 車位宿舍場地商用租金排除喺 rentKind。租金
        // 津貼唔入 rentKind，照歸薪金。
        if rent != nil, !octopusTopUp,
           let rentCat = rentCategory(
               in: merchantLower + " " + lower,
               merchantLower: merchantLower) {
            category = rentCat
        } else if domesticHelper == nil,
                   containsAny(lower, rentSalaryKeywords) {
            category = .salary
        }
        // Round58：信用卡分類固定「其他」（年費財務
        // 費用唔俾年費訂閱搶、現金回贈唔俾回贈商戶
        // 搶、預借現金唔俾現金購物搶）；零售商戶簽
        // 帳喺 creditCardKind 排除，照跟商戶分類。
        // GH341：還款順帶提主題開支嗰陣分類跟返主題
        // （見上面 debt 守衛），唔俾呢度再蓋做其他；
        // 年費／回贈／預借現金／簽賬照舊其他。
        if creditCard != nil, !octopusTopUp,
           !(repaymentTopicCategory && creditCard == .repayment) {
            category = .other
        }
        // Round59：銀行收費／FPS／入票／利息／回贈分
        // 類固定「其他」（戶口月費唔俾訂閱月費搶、利
        // 息唔俾薪金搶、入票唔俾購物搶）；FPS商戶付
        // 款／薪金租金轉帳喺 bankFeesKind 排除。
        if bankFees != nil, !octopusTopUp {
            category = .other
        }
        // Round60：電子錢包增值提現朋友轉帳／消費券錢包
        // 回贈分類固定「其他」；八達通增值照舊交通、錢包
        // 付款商戶消費喺 eWalletKind 排除照跟商戶。
        if eWallet != nil, !octopusTopUp {
            category = .other
        }
        // Round62：便利店／藥妝複合交易分類覆寫，唔俾
        // 購物／便利店商戶表同各 kind 零售排除搶走；
        // 八達通增值照舊交通轉賬。
        if !octopusTopUp,
           let convenienceCat = conveniencePharmacyCategory(
               merchantLower: merchantLower, in: lower) {
            category = convenienceCat
        }
        // Round63：生活服務分類覆寫（洗衣／家居維修
        // 家居水電、寄件快遞雜費），唔俾便利店／購物
        // 商戶表搶走（便利店寄件係雜費唔係便利店）。
        if !octopusTopUp,
           let lifeCat = lifeServiceCategory(
               merchantLower: merchantLower, in: lower) {
            category = lifeCat
        }
        // Round64：街坊維修小服務分類覆寫（修鞋改衫
        // 服飾、修錶手機電腦維修購物、曬相證件相雜
        // 費、電器維修清潔公司家居），唔俾商戶表搶走。
        if !octopusTopUp,
           let repairCat = dailyRepairCategory(
               merchantLower: merchantLower, in: lower) {
            category = repairCat
        }
        // Round54：積分兌換機票分類照舊其他，唔俾商
        // 戶表「機票」搶做交通支出（方向上面已拗返
        // 轉賬）。
        if containsAny(lower, ["積分兌換", "里數兌換",
                               "優惠券兌換", "禮券兌換"]),
           containsAny(lower, travelExpenseKeywords),
           !containsAny(lower, ["已付款", "付款成功",
                                "已成功付款", "已扣除",
                                "已扣賬", "已扣款"]) {
            category = .other
        }
        // Round55：積分兌換訂閱分類照舊其他（方向上
        // 面已拗返轉賬）。
        if containsAny(lower, ["積分兌換", "里數兌換",
                               "優惠券兌換", "禮券兌換"]),
           containsAny(lower, subscriptionExpenseKeywords),
           !containsAny(lower, ["已付款", "付款成功",
                                "已成功付款", "已扣除",
                                "已扣賬", "已扣款"]) {
            category = .other
        }

        // Round56：積分兌換租金分類照舊其他（方向上
        // 面已拗返轉賬）。
        if containsAny(lower, ["積分兌換", "里數兌換",
                               "優惠券兌換", "禮券兌換"]),
           containsAny(lower, rentExpenseKeywords),
           !containsAny(lower, ["已付款", "付款成功",
                                "已成功付款", "已扣除",
                                "已扣賬", "已扣款"]) {
            category = .other
        }
        // Round57：積分兌換薪金分類照舊其他（方向上
        // 面已拗返轉賬）。
        if containsAny(lower, ["積分兌換", "里數兌換",
                               "優惠券兌換", "禮券兌換"]),
           containsAny(lower, salaryIncomeKeywords
               + ["薪金", "工資", "花紅", "出糧"]),
           !containsAny(lower, ["已付款", "付款成功",
                                "已成功付款", "已扣除",
                                "已扣賬", "已扣款"]) {
            category = .other
        }

        // GH342：信用卡還款順帶提主題開支（婚宴訂金／嬰兒
        // 車／裝修訂金／退休金／緊急援助金）分類跟返主題
        // （GH341 規格），喺分類段最尾再定一次，唔俾上面
        // debt／creditCard／bankFees／eWallet 等「其他」
        // 覆寫蓋走——GH341 只守 debt 同 creditCard 兩處，
        // 嬰兒車（購物）／裝修訂金（家居）仍然俾後面覆寫
        // 做其他，婚宴／退休／緊急嗰陣 creditCard 係 nil
        // 先冇事。守衛同 GH341 一致：只限還卡數／結餘
        // 轉戶／信用卡還款，貸款供款／財務費用／年費／
        // 簽賬唔入，嗰啲照舊其他；冇主題嘅還卡數照舊其他。
        let repaymentTopicGuarded =
            (debt == .cardTransfer || debt == .balanceTransfer
             || creditCard == .repayment)
            && !(debt != nil && debt != .cardTransfer
                 && debt != .balanceTransfer)
            && !(creditCard != nil && creditCard != .repayment)
        if repaymentTopicCategory, repaymentTopicGuarded {
            if wedding != nil {
                category = .social
            }
            if baby != nil,
               let babyCat = babyCategory(
                   in: merchantLower + " " + lower,
                   merchantLower: merchantLower) {
                category = babyCat
            }
            if renovation != nil,
               let renovationCat = renovationCategory(
                   in: merchantLower + " " + lower,
                   merchantLower: merchantLower) {
                category = renovationCat
            }
            if retirement != nil,
               let retirementCat = retirementCategory(
                   in: merchantLower + " " + lower,
                   merchantLower: merchantLower) {
                category = retirementCat
            }
            if emergencyFund != nil,
               let emergencyCat = emergencyFundCategory(
                   in: merchantLower + " " + lower,
                   merchantLower: merchantLower) {
                category = emergencyCat
            }
        }

        // 7. 其他不確定因素。
        if best.currencyAmbiguous {
            reviewReasons.append(AppLanguage.text("貨幣符號有歧義（例如 ¥ / 元）", "Currency symbol is ambiguous (e.g. ¥ / 元)"))
        }
        if best.assumedCurrency {
            reviewReasons.append(AppLanguage.text("金額冇貨幣標記，假設港幣，請核對", "Amount has no currency marker — assumed HKD, please check"))
        }
        // Round16：外幣交易＋折合港幣雙金額——港幣嗰個係實際扣賬額，
        // 抽出嚟做 hkdMinor，唔當「多個相近金額」要用戶揀。只認
        // 折合／約／等值標籤貼住嘅港幣金額，結餘港幣唔會誤抽。
        var equivalentHKDMinor = 0
        var equivalentRange: NSRange? = nil
        if best.currencyCode != "HKD" {
            let nsMessage = message as NSString
            for candidate in candidates where candidate.currencyCode == "HKD" && candidate.range != best.range {
                let start = max(0, candidate.range.location - 20)
                let before = nsMessage.substring(with: NSRange(location: start, length: candidate.range.location - start)).lowercased()
                // Overnight round4 A8：裸「約」唔算折合標籤
                // （合約／預約／約定入面嘅約以前會將合約金額
                // 當折合港幣存入 hkdMinor）；要約等值／大約／
                // 約合或者「約」貼住金額先算。比例亦要合理：
                // 同匯率表估算差太遠（打錯一位數）唔好靜默
                // 存入，標待確認俾用戶核對。
                // 裸「約」要獨立企喺金額前面（前一字係標點／
                // 空格／開頭）先算，合約／預約／簽約嗰啲複合
                // 詞尾嘅約唔算。
                let trimmedBefore = before.trimmingCharacters(
                    in: .whitespaces)
                let bareYue: Bool = {
                    guard trimmedBefore.hasSuffix("約") else {
                        return false
                    }
                    guard let last = trimmedBefore.dropLast().last
                    else { return true }
                    return "（(，,、：: ".contains(last)
                }()
                let approxLabel = containsAny(before, [
                        "折合", "等值", "約等值", "大約", "約合",
                        "equivalent", "approx", "converted"])
                    || bareYue
                if approxLabel
                    && !containsAny(before, ["結餘", "餘額", "balance", "手續費", "fee"]) {
                    let estimate = FeatureStore.hkdEquivalent(
                        amountMinor: best.amountMinor,
                        currencyCode: best.currencyCode)
                    if estimate > 0,
                       Double(candidate.amountMinor)
                           < Double(estimate) * 0.4
                           || Double(candidate.amountMinor)
                           > Double(estimate) * 2.5 {
                        reviewReasons.append(AppLanguage.text(
                            "折合港幣金額同匯率估算差太遠，請核對",
                            "Converted HKD amount looks off versus the exchange-rate estimate — please check"))
                    } else {
                        equivalentHKDMinor = candidate.amountMinor
                        equivalentRange = candidate.range
                    }
                    break
                }
            }
        }
        let rivalCandidates = candidates.filter { $0.range != best.range && $0.range != equivalentRange && $0.score >= best.score - 10 && $0.amountMinor != best.amountMinor }
        if !rivalCandidates.isEmpty {
            reviewReasons.append(AppLanguage.text("訊息入面有多個相近金額", "Multiple similar amounts in the message"))
        }
        // GH326：第二個金額貼住「原價／現金回贈」標籤
        // 嗰陣，就算計分好肯定揀啱主金額，都要待確認
        // ——「簽賬 HKD 100，現金回贈 HKD 5」回贈係
        // 另一筆收入定優惠未入賬、「已付款 HKD 160
        // （原價 HKD 200）」實付係咪 160，用戶要核對，
        // 唔好靜靜雞入。rival 計分差太遠（回贈額分數
        // 低主金額十幾分）以前唔會標。明講實付／實收
        // 淨額嗰啲（油站原價／折扣／實付三金額）主金
        // 額已標明，唔標；部分退款「原交易」唔入呢度，
        // 照舊唔使待確認。標籤要貼住第二金額（之前
        // 12 字內），結餘金額唔會俾遠處回贈字眼誤標。
        if rivalCandidates.isEmpty,
           !containsAny(lower, ["實付", "實收", "淨額",
                                "net amount", "net pay"]) {
            let nsMessage = message as NSString
            let hasPromoReferenceAmount = candidates.contains { candidate in
                guard candidate.range != best.range,
                      candidate.range != equivalentRange,
                      candidate.amountMinor != best.amountMinor
                else { return false }
                let start = max(0, candidate.range.location - 12)
                let before = nsMessage.substring(
                    with: NSRange(
                        location: start,
                        length: candidate.range.location - start))
                    .lowercased()
                return containsAny(before, ["原價", "現金回贈"])
            }
            if hasPromoReferenceAmount {
                reviewReasons.append(AppLanguage.text("訊息入面有原價／現金回贈金額，請核對主金額", "Message also shows an original-price / cashback amount — please check the main amount"))
            }
        }
        if best.score <= 0 {
            reviewReasons.append(AppLanguage.text("金額附近冇交易關鍵字", "No transaction keyword near the amount"))
        }

        // Round10：已知轉賬（還款／銀包增值／八達通增值）填埋來源＋目的地，
        // 結餘先會雙邊入賬；其餘方向唔填，唔好俾還款字眼污染支出戶口。
        let transferPair = direction == .transfer
            ? transferAccounts(merchant: merchant, message: message) : nil
        let parsed = ParsedTransaction(
            amountMinor: best.amountMinor,
            currencyCode: best.currencyCode,
            direction: direction,
            merchant: merchant,
            category: category,
            cardLast4: extractCardLast4(from: message),
            needsReview: !reviewReasons.isEmpty,
            reviewReasons: reviewReasons,
            fingerprint: fingerprint(for: message),
            accountName: transferPair?.source ?? (isFXExchange ? "銀行" : ""),
            destinationAccount: transferPair?.destination ?? (isFXExchange ? "現金" : ""),
            hkdMinor: equivalentHKDMinor
        )
        return (.transaction(parsed), nil)
    }

    static func isWalletNotification(_ message: String) -> Bool {
        let first = normalizingSimplifiedChinese(message)
            .components(separatedBy: .newlines)
            .map { normalizedWalletHead($0) }
            .first { !$0.isEmpty } ?? ""
        return first == "銀包" || first == "wallet" || first == "apple pay" || first == "apple 銀包"
    }

    /// 錢包標題正規化：刪走 emoji／符號（例如「📱銀包」），只留文字同空格。
    private static func normalizedWalletHead(_ line: String) -> String {
        let kept = line.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
        return kept.trimmingCharacters(in: .whitespaces)
    }

    /// 全形 ASCII（！至～）轉半形；全形空格轉普通空格。
    private static func normalizingFullWidth(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            if scalar.value >= 0xFF01 && scalar.value <= 0xFF5E,
               let converted = UnicodeScalar(scalar.value - 0xFEE0) {
                result.unicodeScalars.append(converted)
            } else if scalar.value == 0x3000 {
                result.append(" ")
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Round65：簡體中文正規化做繁體香港用詞，俾成個 parser
    /// 嘅繁體關鍵字／商戶／分類表認到內地銀行、支付寶、微信
    /// 支付等簡體訊息（「银行卡消费／转账成功／账户余额／
    /// 工资入账／先买后付」）。先做詞組映射（歧義字同香港
    /// 用詞：余额→餘額、回复→回覆、发放→發放、之后→之後、
    /// 宽带→寬頻、出租车→的士、物业费→管理費、
    /// 空调→冷氣機、冰箱→雪櫃…），再逐字映射無歧義簡體字。
    /// 歧義字唔逐字亂轉：后（皇后）、发（頭髮／發放靠詞組）、
    /// 干（乾洗／幹部）、里（公里）、面（麵包／表面）、表
    /// （手錶／報表靠詞組）都唔入逐字表，唔好改壞繁體商戶名。
    /// 繁體原文除咗少數香港用詞詞組（冰箱→雪櫃、首付→首期）
    /// 之外原封不動，唔影響既有繁體訊息同 fingerprint。
    private static func normalizingSimplifiedChinese(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: {
            $0.value >= 0x4E00 && $0.value <= 0x9FFF
        }) else { return text }
        var result = text
        for (simplified, traditional) in simplifiedPhraseReplacements
        where result.contains(simplified) {
            result = result.replacingOccurrences(
                of: simplified, with: traditional)
        }
        var mapped = ""
        mapped.reserveCapacity(result.count)
        for character in result {
            mapped.append(simplifiedCharacterMap[character] ?? character)
        }
        return mapped
    }

    /// 簡體詞組 → 繁體香港用詞。次序重要：長詞組／專門詞組
    /// 行先（个人所得税先過个税、先消费后付款先過先买后付），
    /// 而且要喺逐字映射之前做，唔係「余额」逐字變咗「余額」
    /// 之後就配唔返詞組。
    private static let simplifiedPhraseReplacements: [(String, String)] = [
        ("先消费后付款", "先消費後付款"), ("先买后付", "先買後付"),
        ("先享后付", "先享後付"), ("个人所得税", "薪俸稅"),
        ("个税", "薪俸稅"), ("工资条", "糧單"), ("年终奖", "年終獎金"),
        ("余额", "餘額"), ("剩余", "剩餘"), ("回复", "回覆"),
        ("恢复", "恢復"), ("复杂", "複雜"), ("重复", "重複"),
        ("发放", "發放"), ("发出", "發出"), ("发送", "發送"),
        ("发现", "發現"), ("发展", "發展"), ("出发", "出發"),
        ("发票", "發票"), ("发薪", "發薪"), ("头发", "頭髮"),
        ("理发", "理髮"), ("美发", "美髮"), ("染发", "染髮"),
        ("烫发", "燙髮"), ("之后", "之後"), ("然后", "然後"),
        ("最后", "最後"), ("后续", "後續"), ("前后", "前後"),
        ("什么", "什麼"), ("怎么", "怎麼"), ("这么", "這麼"),
        ("那么", "那麼"), ("计划", "計劃"), ("规划", "規劃"),
        ("宽带", "寬頻"), ("设置", "設定"),
        ("登录", "登入"), ("激活", "啟用"), ("合同", "合約"),
        ("信息", "資訊"), ("隐私", "私隱"), ("公交费", "交通費"),
        ("公交卡", "交通卡"), ("地铁卡", "交通卡"), ("出租车", "的士"),
        ("物业费", "管理費"), ("燃气", "煤氣"), ("药店", "藥房"),
        ("补习班", "補習社"), ("房贷", "按揭"), ("首付", "首期"),
        ("空调", "冷氣機"), ("冰箱", "雪櫃"), ("返现", "現金回贈"),
        ("返利", "回贈"), ("压岁钱", "利是"), ("尿不湿", "尿片"),
        ("纸尿裤", "尿片"), ("手表", "手錶"), ("报表", "報表"),
        ("杂志", "雜誌"), ("雇主", "僱主"), ("网点", "分行"),
        ("支行", "分行"), ("准备", "準備"), ("标准", "標準"),
        ("准确", "準確"), ("准时", "準時"), ("注册", "註冊"),
        ("注销", "註銷"), ("备注", "備註"), ("注释", "註釋"),
        ("旅游", "旅遊"), ("游戏", "遊戲"), ("游览", "遊覽"),
        ("游客", "遊客"), ("游玩", "遊玩"), ("游乐", "遊樂"),
        ("游行", "遊行"), ("弥补", "彌補"),
        // Round66：交易生命週期＋錢包簡體寫法（冲正／
        // 撤销交易／作废／拍住赏／贝宝）。
        ("冲正", "沖正"), ("撤销", "撤銷"), ("作废", "作廢"),
        ("拍住赏", "拍住賞"), ("贝宝", "貝寶"),
        // Parser round5：銀聯／二維碼／雲閃付簡體寫法，
        // 「联／维／闪」唔喺逐字表，靠詞組先認到
        // FPS x 銀聯二維碼同銀聯卡訊息。
        ("银联", "銀聯"), ("二维码", "二維碼"),
        ("云闪付", "雲閃付"), ("转数快", "轉數快"),
        // Overnight round4 A6：花呗／借呗簡體，呗唔喺逐字表。
        ("花呗", "花唄"), ("借呗", "借唄")
    ]

    /// 無歧義簡體字 → 繁體字逐字表（每項啱啱兩個字：簡體＋
    /// 繁體）。只收銀行／付款訊息同日常商戶分類用得著嘅字，
    /// 唔追求全表；歧義字（后／发／干／里／面／表／复／余）
    /// 唔入表，靠上面詞組處理。
    private static let simplifiedCharacterMap: [Character: Character] = {
        var map: [Character: Character] = [:]
        for pair in [
            "账賬", "户戶", "银銀", "转轉", "汇匯", "资資", "缴繳", "验驗",
            "证證", "码碼", "权權", "确確", "请請", "设設", "额額", "币幣",
            "购購", "费費", "宝寶", "云雲", "国國", "贷貸", "记記", "储儲",
            "兑兌", "险險", "赔賠", "赠贈", "奖獎", "励勵", "积積", "礼禮",
            "红紅", "话話", "热熱", "线線", "询詢", "冻凍", "结結", "补補",
            "办辦", "续續", "订訂", "阅閱", "会會", "医醫", "疗療", "药藥",
            "诊診", "厅廳", "饭飯", "场場", "铁鐵", "车車", "机機", "飞飛",
            "学學", "课課", "训訓", "习習", "书書", "图圖", "电電", "气氣",
            "网網", "络絡", "脑腦", "软軟", "欢歡", "乐樂", "买買", "卖賣",
            "产產", "亲親", "仅僅", "从從", "仓倉", "价價", "众眾", "优優",
            "体體", "内內", "册冊", "写寫", "农農", "决決", "况況", "净淨",
            "击擊", "创創", "删刪", "刚剛", "务務", "动動", "劳勞",
            "势勢", "勋勳", "华華", "单單", "卫衛", "历歷", "压壓", "县縣",
            "参參", "双雙", "变變", "号號", "叹嘆", "吗嗎", "听聽", "启啟",
            "员員", "响響", "团團", "园園", "围圍", "圆圓", "圣聖", "坏壞",
            "坚堅", "执執", "扩擴", "扫掃", "扬揚", "扰擾", "抚撫", "抢搶",
            "护護", "报報", "担擔", "拟擬", "拥擁", "拦攔", "拨撥", "择擇",
            "挂掛", "挠撓", "挡擋", "挣掙", "挤擠", "挥揮", "捞撈", "损損",
            "换換", "据據", "掷擲", "摆擺", "摇搖", "摊攤", "撑撐", "敌敵",
            "数數", "断斷", "无無", "旧舊", "时時", "间間", "点點", "显顯",
            "晋晉", "晒曬", "晓曉", "晕暈", "暂暫", "术術", "杀殺", "杂雜",
            "杠槓", "条條", "来來", "杨楊", "极極", "构構", "枢樞",
            "枣棗", "枪槍", "枫楓", "柜櫃", "柠檸", "标標", "栈棧", "栋棟",
            "栏欄", "树樹", "样樣", "梦夢", "检檢", "楼樓", "榄欖", "樱櫻",
            "橱櫥", "欧歐", "残殘", "毁毀", "万萬", "亿億", "两兩", "块塊",
            "个個", "为為", "与與", "于於", "还還", "这這", "们們", "谁誰",
            "对對", "给給", "让讓", "将將", "应應", "该該", "须須", "么麼",
            "门門", "问問", "闻聞", "闲閒", "闷悶", "闹鬧", "关關", "开開",
            "并並", "异異", "弃棄", "张張", "弯彎", "弹彈", "强強",
            "归歸", "当當", "录錄", "彻徹", "径徑", "忆憶", "忧憂", "怀懷",
            "态態", "怜憐", "惊驚", "惧懼", "惨慘", "惩懲", "惯慣", "恼惱",
            "悬懸", "悭慳", "悯憫", "恶惡", "愤憤", "愿願", "庆慶", "节節",
            "龄齡", "东東", "区區", "镇鎮", "乡鄉", "层層", "厨廚", "阳陽",
            "桥橋", "馆館", "铺鋪", "盐鹽", "饼餅", "鱼魚", "虾蝦", "鸡雞",
            "鸭鴨", "猪豬", "裤褲", "袜襪", "镜鏡", "饰飾", "项項", "链鏈",
            "环環", "画畫", "视視", "说說", "语語", "词詞", "读讀", "讲講",
            "试試", "题題", "爱愛", "丑醜", "远遠", "饿餓", "凉涼", "湿濕",
            "轻輕", "难難", "简簡", "错錯", "独獨", "别別", "类類", "种種",
            "闭閉", "静靜", "骑騎", "驾駕", "驶駛", "边邊", "顶頂", "赚賺",
            "亏虧", "赢贏", "输輸", "寻尋", "丢丟", "捡撿", "领領", "辞辭",
            "职職", "经經", "审審", "许許", "规規", "则則", "约約", "监監",
            "识識", "档檔", "铜銅", "钢鋼", "铝鋁", "锡錫", "铅鉛", "锌鋅",
            "矿礦", "叶葉", "饮飲", "宾賓", "师師", "级級", "专專", "伤傷",
            "签簽", "导導", "盘盤", "业業", "调調", "递遞", "锅鍋", "烧燒",
            "岁歲", "纸紙", "养養", "广廣", "湾灣", "铢銖", "纽紐", "马馬",
            "镑鎊", "韩韓", "长長", "达達", "阁閣", "麦麥", "现現", "销銷",
            "营營", "宽寬", "频頻", "妆妝", "肤膚", "宠寵", "猫貓",
            "粮糧", "婴嬰", "纱紗", "钻鑽", "丧喪", "装裝", "满滿", "减減",
            "贵貴", "终終", "滞滯", "纳納", "税稅", "戏戲", "竞競",
            "剧劇", "温溫", "尔爾", "邮郵", "编編", "协協", "议議", "细細",
            "隐隱", "咨諮", "总總", "维維", "钱錢", "预預", "罚罰", "儿兒",
            "传傳", "债債", "凭憑", "备備", "处處", "带帶", "帮幫", "绝絕",
            "认認", "论論", "评評", "误誤", "诺諾", "财財", "败敗", "货貨",
            "贴貼", "赞贊", "载載", "辑輯", "过過", "进進", "风風", "黄黃"
        ] {
            let characters = Array(pair)
            if characters.count == 2 {
                map[characters[0]] = characters[1]
            }
        }
        return map
    }()

    /// 由寄件人／訊息內容推斷戶口名稱，俾待確認卡顯示戶口 chip。
    static func inferAccountName(sender: String?, message: String) -> String {
        // Round65：簡體寄件人／訊息（支付宝／微信支付／银行卡）
        // 先正規化，戶口推斷先認到支付寶／銀行等繁體字眼。
        let haystack = normalizingSimplifiedChinese(
            (sender ?? "") + " " + message).lowercased()
        // 八達通增值嘅來源係信用卡／Mox，八達通係目的地，唔係來源戶口。
        if isOctopusTopUp(merchant: "", message: haystack) {
            return "信用卡"
        }
        if haystack.contains("八達通") || haystack.contains("octopus") {
            return "八達通"
        }
        // Parser round5：「轉數快 x 銀聯二維碼支付」
        // （2026-12-14 推出）係經轉數快直接由銀行戶口
        // 扣賬，唔係碌銀聯信用卡；Mox 係參與機構之一，
        // 呢類訊息唔可以俾下面 mox→信用卡搶走。
        if isFPSUnionPayQRWording(haystack) {
            return "銀行"
        }
        if haystack.contains("mox") {
            return "信用卡"
        }
        if haystack.contains("wechat") || haystack.contains("微信") {
            return "WeChat Pay"
        }
        if haystack.contains("alipay") || haystack.contains("支付寶") {
            return "AlipayHK"
        }
        // GH326：payment 唔係 PayMe，要字界判斷。
        if containsPayMeWord(haystack) {
            return "PayMe"
        }
        // Round66：Tap&Go（拍住賞）／BoC Pay／PayPal（貝寶）
        // 係錢包戶口，唔好跌做現金；排喺信用卡／銀行之前，
        // 「BoC Pay 付款」唔俾中銀字眼搶做銀行。八達通銀包
        // 上面已回「八達通」。
        if haystack.contains("tap&go") || haystack.contains("tap & go")
            || haystack.contains("tap and go") || haystack.contains("拍住賞") {
            return "Tap&Go"
        }
        if haystack.contains("boc pay") || haystack.contains("bocpay") {
            return "BoC Pay"
        }
        if haystack.contains("paypal") || haystack.contains("貝寶") {
            return "PayPal"
        }
        if haystack.contains("信用卡") || haystack.contains("credit card") {
            return "信用卡"
        }
        // Parser round5：提款卡／借記卡／扣賬卡係直接
        // 扣銀行戶口，唔係信用卡——銀聯提款卡、
        // Mastercard debit 唔好俾卡組織名搶做信用卡。
        if haystack.contains("提款卡") || haystack.contains("借記卡")
            || haystack.contains("扣賬卡") || haystack.contains("debit card")
            || haystack.contains("debit卡") {
            return "銀行"
        }
        // Parser round5：卡組織名（銀聯／UnionPay／
        // 雲閃付／Mastercard／萬事達／JCB／Visa 卡）
        // 以前完全冇認，簽賬訊息會跌做「現金」。
        // 裸 visa 唔算（簽證費訊息都有 visa），要夾卡／
        // card；銀聯二維碼經轉數快嗰種上面已回銀行。
        if haystack.contains("銀聯") || haystack.contains("unionpay")
            || haystack.contains("雲閃付")
            || haystack.contains("mastercard") || haystack.contains("萬事達")
            || haystack.contains("jcb")
            || haystack.contains("visa卡") || haystack.contains("visa card")
            || haystack.contains("美國運通") || haystack.contains("amex") {
            return "信用卡"
        }
        // 香港常見銀行／發卡機構：之前只有匯豐／恒生／中銀，
        // 渣打／DBS／AEON／星展／東亞等訊息會跌做「現金」。
        if haystack.contains("bochk") || haystack.contains("中銀") || haystack.contains("恒生") || haystack.contains("hang seng") || haystack.contains("hsbc") || haystack.contains("匯豐")
            || haystack.contains("渣打") || haystack.contains("standard chartered") || haystack.contains("dbs") || haystack.contains("星展")
            || haystack.contains("眾安") || haystack.contains("za bank") || haystack.contains("aeon")
            || haystack.contains("東亞") || haystack.contains("大新") || haystack.contains("dah sing")
            || haystack.contains("建行") || haystack.contains("工銀") || haystack.contains("icbc")
            || haystack.contains("花旗") || haystack.contains("citibank") || haystack.contains("富邦") || haystack.contains("fubon")
            // Round66：香港虛擬銀行寄件人（Mox 上面已回信用卡、
            // ZA／眾安上面已有）——Livi 理慧／WeLab 匯立／
            // Fusion 富融／Ant 螞蟻／Airstar 天星／PAO 平安
            // 壹賬通，唔好跌做現金。Fusion 要夾 bank／富融
            // （裸 Fusion 係超市）、平安要夾壹賬通／PAO Bank
            // （裸平安係保險）、Ant 要夾 bank（裸 ant 唔算）。
            || haystack.contains("livi") || haystack.contains("理慧")
            || haystack.contains("welab") || haystack.contains("匯立")
            || haystack.contains("fusion bank") || haystack.contains("富融")
            || haystack.contains("ant bank") || haystack.contains("螞蟻銀行")
            || haystack.contains("airstar") || haystack.contains("天星銀行")
            || haystack.contains("pao bank") || haystack.contains("平安壹賬通")
            // Parser round5：轉數快 x 銀聯二維碼首批
            // 參與機構入面之前未認嘅銀行（交銀／招商
            // 永隆／大眾銀行／浦發／Ele Bank），唔好
            // 跌做現金。大眾要夾銀行（裸大眾唔算）。
            || haystack.contains("交銀") || haystack.contains("交通銀行")
            || haystack.contains("bank of communications")
            || haystack.contains("永隆") || haystack.contains("cmb wing lung")
            || haystack.contains("大眾銀行") || haystack.contains("public bank")
            || haystack.contains("浦發") || haystack.contains("上海浦東")
            || haystack.contains("shanghai pudong")
            || haystack.contains("ele bank") {
            return "銀行"
        }
        if haystack.contains("銀包") || haystack.contains("wallet") || haystack.contains("apple pay") {
            return "信用卡"
        }
        // GH326：英文「debited from account／credited to account」
        // 同中文戶口一樣係銀行戶口，唔好跌做現金（裸 account
        // 唔算，商戶名／accounting 費用唔好誤中）。
        if haystack.contains("銀行") || haystack.contains("bank") || haystack.contains("戶口") || haystack.contains("帳戶")
            || haystack.contains("debited from") || haystack.contains("credited to") {
            return "銀行"
        }
        return "現金"
    }

    /// 正規化訊息後做 SHA256，用嚟防止同一條訊息重複入帳。
    static func fingerprint(for message: String) -> String {
        // Round65：簡體同繁體同一條訊息要同一個 fingerprint，
        // 唔好簡繁各入一次帳；全形亦一併正規化，同 parse()
        // 入面用正規化訊息計嘅 fingerprint 對齊。
        // Round53 fuzz3：再剝不可見格式字元——同一通知黐住
        // 零寬／BOM（由網頁／其他 app 轉貼常見）以前 fingerprint
        // 唔同，exact 去重擋唔住，同一 sender merge 又唔合，
        // 直接入多一筆待確認。冇不可見字元嘅訊息 hash 不變。
        let normalized = normalizingSimplifiedChinese(
                normalizingFullWidth(
                    LedgerSearch.strippingInvisibleFormatCharacters(message)))
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 解析捷徑傳入嘅金額字串，例如 "HK$12.50"、"HKD 342.50"、"¥88.00"、"12.5"。
    /// 冇貨幣標記嗰陣預設港幣（錢包點卡自動化傳入嘅通常係純數字）。
    /// ¥ / ￥ 喺呢度當日圓（同 parse() 嘅 normalizeCurrency 一致）；
    /// CNY 只喺明確寫 CNY／RMB／人民幣嗰陣先判。
    static func parseAmountString(_ raw: String) -> (amountMinor: Int, currencyCode: String)? {
        // Round65：人民币／港币等簡體貨幣名先正規化做人民幣／港幣。
        let text = normalizingSimplifiedChinese(normalizingFullWidth(raw))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 200 else { return nil }
        let upper = text.uppercased()
        var currencyCode = "HKD"
        // Round10 外幣行先，唔好俾通用「$」將 NT$／S$／A$ 當港幣：
        // 台灣／新加坡／澳門／澳洲旅行付款以前會入錯幣別。
        if upper.contains("TWD") || upper.contains("NT$") || text.contains("台幣") || text.contains("新台幣") {
            currencyCode = "TWD"
        } else if upper.contains("SGD") || (upper.contains("S$") && !upper.contains("US$")) || text.contains("新加坡") || text.contains("坡幣") {
            currencyCode = "SGD"
        } else if upper.contains("MOP") || text.contains("澳門") {
            currencyCode = "MOP"
        } else if upper.contains("AUD") || upper.contains("A$") || text.contains("澳元") || text.contains("澳幣") {
            currencyCode = "AUD"
        } else if upper.contains("CAD") || upper.contains("C$") || text.contains("加元") || text.contains("加幣") {
            currencyCode = "CAD"
        } else if upper.contains("NZD") || upper.contains("NZ$") || text.contains("紐元") || text.contains("紐幣") {
            currencyCode = "NZD"
        } else if upper.contains("CHF") || text.contains("瑞士法郎") {
            currencyCode = "CHF"
        } else if upper.contains("MYR") || text.contains("馬幣") {
            currencyCode = "MYR"
        } else if upper.contains("PHP") || text.contains("₱") || text.contains("披索") {
            currencyCode = "PHP"
        } else if upper.contains("IDR") || text.contains("印尼盾") {
            currencyCode = "IDR"
        } else if upper.contains("VND") || text.contains("₫") || text.contains("越南盾") {
            currencyCode = "VND"
        } else if upper.contains("INR") || text.contains("₹") || text.contains("盧比") {
            currencyCode = "INR"
        } else if upper.contains("AED") || text.contains("迪拉姆") {
            currencyCode = "AED"
        } else if let travelCode = ["SEK", "NOK", "DKK", "PLN",
                                      "CZK", "HUF", "TRY", "ZAR",
                                      "MXN", "BRL", "SAR", "QAR",
                                      "LKR", "PKR", "BDT", "MMK",
                                      "KHR", "BND", "KWD", "BHD",
                                      "OMR"].first(where: {
            upper.range(of: "(?<![A-Z])" + $0 + "(?![A-Z])",
                        options: .regularExpression) != nil
        }) {
            // Parser round9：新旅行貨幣（TRY 唔可以俾
            // ENTRY 入面嘅子字串誤中，要字界）。
            currencyCode = travelCode
        } else if upper.contains("CNY") || upper.contains("RMB") || text.contains("人民幣") {
            currencyCode = "CNY"
        } else if upper.contains("USD") || upper.contains("US$") || text.contains("美元") {
            currencyCode = "USD"
        } else if upper.contains("JPY") || text.contains("日圓") || text.contains("日元") || text.contains("円") || text.contains("¥") || text.contains("￥") {
            currencyCode = "JPY"
        } else if upper.contains("KRW") || text.contains("韓元") || text.contains("韓圜") || text.contains("₩") || text.contains("원") {
            currencyCode = "KRW"
        } else if upper.contains("THB") || text.contains("泰銖") || text.contains("泰幣") || text.contains("฿") || text.contains("บาท") {
            currencyCode = "THB"
        } else if upper.contains("EUR") || text.contains("€") || text.contains("歐元") {
            currencyCode = "EUR"
        } else if upper.contains("GBP") || text.contains("£") || text.contains("英鎊") {
            currencyCode = "GBP"
        } else if upper.contains("HKD") || upper.contains("HK$") || text.contains("港幣") || text.contains("港元") || text.contains("元") {
            // 「港幣 123.45」「123.45 港元」「123 元」：香港情境預設港幣。
            currencyCode = "HKD"
        }
        // 抽出第一個數字（容許千分位逗號同小數點），負號當支出金額嘅絕對值。
        // 兩段式 NSRegularExpression，唔用 String.range 嘅 regex guard：
        // (1) 先拎成個數字串——逗號兩邊都係數字嗰陣成串拎晒，包括畸形
        //     千分位（1,23／12,34,567／1,2345）同三位小數（100.123），
        //     唔俾 regex 截段誤讀（例如將 1,23 讀做 123 或者 23）；
        // (2) 再驗證成串必須完全符合合法格式：冇逗號嘅整數，或者
        //     1-3 位首組＋每組啱啱 3 位嘅千分位，之後可選 1-2 位小數。
        //     驗唔過成個拒絕，唔退而求其次拎後面嘅數字。
        // Overnight Part A A1：子單位金額「.50」以前第一段
        // 只拎到「50」，變 HK$50（100 倍）；數字串要連埋
        // 開頭小數點一齊拎，嚴格驗證亦容許「.50」格式。
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        // Overnight round21：VND／IDR 點千分位（1.500.000）
        // 數字串要連埋啲點一齊拎，唔好拎到「1.500」截段；
        // 嚴格驗證嗰陣每組啱啱 3 位先當千分位。
        let isDotThousandsCurrency = currencyCode == "VND"
            || currencyCode == "IDR"
        guard let runRegex = try? NSRegularExpression(
            pattern: isDotThousandsCurrency
                ? "[0-9]+(?:[.,][0-9]+)*|\\.[0-9]+"
                : "[0-9]+(?:,[0-9]+)*(?:\\.[0-9]+)?|\\.[0-9]+",
            options: []),
            let runMatch = runRegex.firstMatch(in: text, range: fullRange) else { return nil }
        // 數字串前面緊貼逗號（「HKD ,50」）或者多一個小數點
        // （「..50」）係畸形金額，唔好拎後半截「50」當
        // HK$50。「HKD .50」／「$.50」數字串本身連小數點，
        // 前面係空格／貨幣符號，唔受影響。
        if runMatch.range.location > 0 {
            let before = nsText.substring(
                with: NSRange(location: runMatch.range.location - 1,
                              length: 1))
            let runText = nsText.substring(with: runMatch.range)
            if before == ","
                || (before == "." && runText.hasPrefix(".")) {
                return nil
            }
        }
        // 科學記數「1e30」以前只拎到「1」變 HK$1.00：金額欄位唔應該
        // 有科學記數，見到就成個拒絕，唔好截段誤讀。數字串後面
        // 緊貼「.數字／,數字」（「.50.60」「100..50」）同樣係
        // 畸形，成個拒絕，唔截段拎前半截。
        let afterRun = runMatch.range.location + runMatch.range.length
        if afterRun < nsText.length {
            let suffix = nsText.substring(from: afterRun)
            if suffix.range(of: #"^(?:[eE][+-]?[0-9]|[.,][0-9])"#,
                            options: .regularExpression) != nil {
                return nil
            }
        }
        let amountToken = nsText.substring(with: runMatch.range)
        let nsToken = amountToken as NSString
        // Parser round9：3 位小數只俾 KWD／BHD／OMR，
        // 港幣「100.123」照舊成個拒絕，唔截段誤讀。
        // Overnight round2：跟 CurrencyMinorUnits 唯一定義
        // （行為不變，唔再各寫一份清單）。
        let decimalPlaces = CurrencyMinorUnits
            .exponent(for: currencyCode) == 3 ? "1,3" : "1,2"
        guard let strictRegex = try? NSRegularExpression(
            pattern: (isDotThousandsCurrency
                ? "[0-9]{1,3}(?:\\.[0-9]{3})+|"
                : "")
                + "(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)"
                + "(?:\\.[0-9]{" + decimalPlaces + "})?"
                + "|\\.[0-9]{" + decimalPlaces + "}",
            options: []),
            let strictMatch = strictRegex.firstMatch(
                in: amountToken,
                range: NSRange(location: 0, length: nsToken.length)),
            strictMatch.range.location == 0,
            strictMatch.range.length == nsToken.length else { return nil }
        guard let amountMinor = minorUnits(amountToken: amountToken, currencyCode: currencyCode) else { return nil }
        guard amountMinor > 0 else { return nil }
        return (amountMinor: amountMinor, currencyCode: currencyCode)
    }

    // MARK: - 中文數字金額（俾語音入帳／手動輸入用）

    /// 將中文／阿拉伯數字金額文字轉做港幣 minor units（分），搵唔到金額回 nil。
    /// 支援中文數字（十／百／千／萬／億、兩、廿／卅、大寫壹佰貳拾）＋ 蚊／元／圓
    /// ＋ 半／毫・角（0.1）／仙・分（0.01），例如「六十蚊」→ 6000、
    /// 「十二蚊五毫」→ 1250、「十二蚊半」→ 1250、「兩千蚊」→ 200000；
    /// 亦支援阿拉伯數字，例如「60蚊」→ 6000。永遠搵第一個金額。
    ///
    /// Round13 口語省略位：尾數單字跟喺百／千／萬／億後面嗰陣，省略咗下一級單位，
    /// 「三百五」係 350 唔係 305、「千二」係 1200、「萬五」係 15000、
    /// 「一百二」係 120、「一千二百三」係 1230；寫明零就唔省略（「三百零五」= 305）。
    /// 冇「蚊」都得（手動輸入／語音漏講）：「食飯三百五」「食飯 60」「$60」，
    /// 但裸金額要避開日期／時間／量詞／電話號碼（「三月十五」「一百個人」
    /// 「91234567」唔當金額），同埋「幾百蚊」呢啲唔確定金額回 nil。
    static func parseChineseAmount(_ text: String) -> Int? {
        // Round65：两万五千元等簡體中文金額先正規化做兩萬五千元。
        let chars = Array(normalizingSimplifiedChinese(
            normalizingFullWidth(text)))
        if let explicit = explicitChineseAmount(chars) {
            return explicit
        }
        return bareChineseAmount(chars)
    }

    /// 有蚊／元／圓單位嘅金額（第一個成功解析嘅）。
    private static func explicitChineseAmount(_ chars: [Character]) -> Int? {
        var index = 0
        while index < chars.count {
            let unit = chars[index]
            guard unit == "蚊" || unit == "元" || unit == "圓" else {
                index += 1
                continue
            }
            // 「半蚊」= 0.5（前面唔可以黐住其他數字）。
            if index > 0 && chars[index - 1] == "半"
                && (index - 1 == 0 || !isChineseAmountChar(chars[index - 2])) {
                return 50
            }
            // 向前搵數字部分（中文數字／阿拉伯數字／小數點）。
            var start = index
            while start > 0 && isChineseAmountChar(chars[start - 1]) {
                start -= 1
            }
            // 「幾百蚊」金額唔確定，跳過呢個，繼續搵後面嘅實數。
            if start < index && !(start > 0 && chars[start - 1] == "幾") {
                // 黐住嘅逗號（「,三百五蚊」）唔係數字一部分，trim 走先解。
                var numberChars = Array(chars[start ..< index])
                while numberChars.first == "," { numberChars.removeFirst() }
                while numberChars.last == "," { numberChars.removeLast() }
                if var totalDollars = chineseOrArabicDollars(numberChars) {
                    // 後面可選嘅半／毫・角／仙・分，例如「十二蚊半」、「十二蚊五毫」。
                    var cursor = index + 1
                    while cursor < chars.count {
                        if chars[cursor] == "半" {
                            totalDollars += Decimal(1) / 2
                            cursor += 1
                            break
                        }
                        var tokenEnd = cursor
                        while tokenEnd < chars.count && isChineseAmountChar(chars[tokenEnd]) {
                            tokenEnd += 1
                        }
                        if tokenEnd == cursor || tokenEnd >= chars.count {
                            break
                        }
                        let fractionUnit = chars[tokenEnd]
                        guard fractionUnit == "毫" || fractionUnit == "角" || fractionUnit == "毛"
                            || fractionUnit == "仙" || fractionUnit == "分" else {
                            break
                        }
                        let tokenChars = Array(chars[cursor ..< tokenEnd])
                        guard let tokenValue = chineseNumeralValue(tokenChars) ?? arabicIntegerValue(tokenChars) else {
                            break
                        }
                        if fractionUnit == "毫" || fractionUnit == "角" || fractionUnit == "毛" {
                            // 毫位只可以係一位數，「三百五毫」唔當 35 元加落去。
                            guard tokenValue <= 9 else { break }
                            totalDollars += Decimal(tokenValue) / 10
                        } else {
                            guard tokenValue <= 99 else { break }
                            totalDollars += Decimal(tokenValue) / 100
                        }
                        cursor = tokenEnd + 1
                    }
                    if let minor = minorUnits(fromDollars: totalDollars) {
                        return minor
                    }
                }
            }
            index += 1
        }
        return nil
    }

    /// 裸金額跟尾唔可以係呢啲字（日期／時間／量詞／單位），係嘅話唔當金額。
    private static let bareAmountBlockedSuffix: Set<Character> = [
        "幾", "個", "件", "人", "次", "隻", "本", "張", "條", "支", "瓶", "盒",
        "包", "袋", "碗", "杯", "碟", "年", "月", "日", "號", "點", "時", "分",
        "秒", "折", "成", "倍", "歲", "樓", "層", "線", "里", "米", "克", "斤",
        "打", "對", "雙", "套", "組", "名", "位", "間", "房", "車", "站",
        "半", "蚊", "元", "圓"
    ]

    /// 裸金額開頭唔可以黐住呢啲字（「幾百」「第三百」「月十五」唔當金額）。
    private static let bareAmountBlockedPrefix: Set<Character> = ["幾", "第", "月", "日"]

    /// 冇蚊／元／圓單位嘅裸金額：「食飯三百五」「食飯 60」「$60」「五毫」。
    /// 中文裸金額必須有單位（十／百／千／萬／億／廿／卅）而且唔係單字單位
    /// （「萬寧」「百佳」「十字牌」唔會中招）；阿拉伯裸數字最多 7 位整數
    /// （$ 開頭放寬到 9 位），擋電話號碼；兩者都要避開日期／量詞跟尾。
    private static func bareChineseAmount(_ chars: [Character]) -> Int? {
        var index = 0
        while index < chars.count {
            let ch = chars[index]
            if isChineseAmountChar(ch) && ch != "." && ch != "點" && !(ch >= "0" && ch <= "9") {
                var end = index
                while end < chars.count && isChineseAmountChar(chars[end]) {
                    end += 1
                }
                let run = Array(chars[index ..< end])
                let previous: Character? = index > 0 ? chars[index - 1] : nil
                let next: Character? = end < chars.count ? chars[end] : nil
                // 單字數字＋毫／仙：「五毫」= 0.5、「五仙」= 0.05。
                if run.count == 1, let digit = singleChineseDigit(run[0]),
                   let next = next,
                   next == "毫" || next == "角" || next == "毛" || next == "仙" || next == "分",
                   !(previous.map { bareAmountBlockedPrefix.contains($0) } ?? false) {
                    let minor = (next == "仙" || next == "分") ? digit : digit * 10
                    if minor > 0 {
                        return minor
                    }
                    index = end
                    continue
                }
                let hasUnit = run.contains { chineseUnitPlace($0) != nil || $0 == "廿" || $0 == "卅" }
                let longEnough = run.count >= 2 || run[0] == "廿" || run[0] == "卅"
                let prefixOK = !(previous.map { bareAmountBlockedPrefix.contains($0) } ?? false)
                let suffixOK = !(next.map {
                    bareAmountBlockedSuffix.contains($0)
                        || $0 == "毫" || $0 == "角" || $0 == "毛" || $0 == "仙" || $0 == "分"
                } ?? false)
                var trimmedRun = run
                while trimmedRun.first == "," { trimmedRun.removeFirst() }
                while trimmedRun.last == "," { trimmedRun.removeLast() }
                if hasUnit && longEnough && prefixOK && suffixOK,
                   let dollars = chineseOrArabicDollars(trimmedRun),
                   let minor = minorUnits(fromDollars: dollars) {
                    return minor
                }
                index = end
                continue
            }
            if ch >= "0" && ch <= "9" {
                var end = index
                while end < chars.count && ((chars[end] >= "0" && chars[end] <= "9") || chars[end] == ",") {
                    end += 1
                }
                let intPart = Array(chars[index ..< end])
                var fractionPart: [Character] = []
                if end < chars.count && chars[end] == "."
                    && end + 1 < chars.count && chars[end + 1] >= "0" && chars[end + 1] <= "9" {
                    var fractionEnd = end + 1
                    while fractionEnd < chars.count && chars[fractionEnd] >= "0" && chars[fractionEnd] <= "9" {
                        fractionEnd += 1
                    }
                    fractionPart = Array(chars[(end + 1) ..< fractionEnd])
                    end = fractionEnd
                }
                let previous: Character? = index > 0 ? chars[index - 1] : nil
                let next: Character? = end < chars.count ? chars[end] : nil
                let digitCount = intPart.filter { $0 >= "0" && $0 <= "9" }.count
                var commaOK = true
                if intPart.contains(",") {
                    let groups = String(intPart).split(separator: ",", omittingEmptySubsequences: false)
                    commaOK = groups.count >= 2
                        && (1 ... 3).contains(groups[0].count)
                        && groups.dropFirst().allSatisfy { $0.count == 3 }
                }
                let prefixBad = previous.map {
                    ($0 >= "a" && $0 <= "z") || ($0 >= "A" && $0 <= "Z")
                        || $0 == "-" || $0 == "." || $0 == ":" || $0 == "："
                        || $0 == "幾" || $0 == "第"
                } ?? false
                let suffixBad = next.map {
                    ($0 >= "a" && $0 <= "z") || ($0 >= "A" && $0 <= "Z")
                        || $0 == "-" || $0 == "." || $0 == ":" || $0 == "：" || $0 == "%"
                        || bareAmountBlockedSuffix.contains($0)
                        || $0 == "毫" || $0 == "角" || $0 == "毛" || $0 == "仙" || $0 == "分"
                } ?? false
                let maxDigits = previous == Character("$") ? 9 : 7
                if commaOK && !prefixBad && !suffixBad
                    && digitCount <= maxDigits && fractionPart.count <= 2 {
                    var token = String(intPart.filter { $0 >= "0" && $0 <= "9" })
                    if !fractionPart.isEmpty {
                        token += "." + String(fractionPart)
                    }
                    if let dollars = Decimal(string: token),
                       let minor = minorUnits(fromDollars: dollars) {
                        return minor
                    }
                }
                index = end
                continue
            }
            index += 1
        }
        return nil
    }

    /// 元（Decimal）→ minor units；超大金額回 nil，唔俾 intValue 溢出亂值／crash。
    private static func minorUnits(fromDollars dollars: Decimal) -> Int? {
        var scaled = dollars * Decimal(100)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        guard rounded > 0, rounded <= Decimal(9_000_000_000_000_000) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }

    private static func isChineseAmountChar(_ ch: Character) -> Bool {
        if singleChineseDigit(ch) != nil {
            return true
        }
        return chineseUnitPlace(ch) != nil || ch == "廿" || ch == "卅" || ch == "." || ch == "點" || ch == ","
    }

    /// 單位位值：十／拾 10、百／佰 100、千／仟 1000、萬 10000、億 100000000。
    private static func chineseUnitPlace(_ ch: Character) -> Int? {
        switch ch {
        case "十", "拾": return 10
        case "百", "佰": return 100
        case "千", "仟": return 1000
        case "萬": return 10000
        case "億": return 100000000
        default: return nil
        }
    }

    private static func singleChineseDigit(_ ch: Character) -> Int? {
        switch ch {
        case "零", "0":
            return 0
        case "一", "壹", "1":
            return 1
        case "二", "兩", "貳", "2":
            return 2
        case "三", "參", "3":
            return 3
        case "四", "肆", "4":
            return 4
        case "五", "伍", "5":
            return 5
        case "六", "陸", "6":
            return 6
        case "七", "柒", "7":
            return 7
        case "八", "捌", "8":
            return 8
        case "九", "玖", "9":
            return 9
        default:
            return nil
        }
    }

    private static func arabicIntegerValue(_ chars: [Character]) -> Int? {
        guard !chars.isEmpty, chars.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        return Int(String(chars))
    }

    /// 數字文字轉做元（Decimal），支援純阿拉伯數字、小數點（「60.5蚊」「六十點五蚊」）同中文數字。
    private static func chineseOrArabicDollars(_ chars: [Character]) -> Decimal? {
        guard !chars.isEmpty else { return nil }
        if let pointIndex = chars.firstIndex(where: { $0 == "點" || $0 == "." }) {
            guard pointIndex + 1 < chars.count else { return nil }
            let intPart = Array(chars[..<pointIndex])
            let fractionPart = Array(chars[(pointIndex + 1)...])
            guard !fractionPart.isEmpty else { return nil }
            var fractionString = "0."
            for digitChar in fractionPart {
                guard let digit = singleChineseDigit(digitChar) else { return nil }
                fractionString += String(digit)
            }
            let intValue: Decimal
            if intPart.isEmpty {
                intValue = Decimal(0)
            } else if let parsed = chineseOrArabicDollars(intPart) {
                intValue = parsed
            } else {
                return nil
            }
            guard let fractionValue = Decimal(string: fractionString) else { return nil }
            return intValue + fractionValue
        }
        if chars.allSatisfy({ ($0 >= "0" && $0 <= "9") || $0 == "," }),
           chars.contains(where: { $0 >= "0" && $0 <= "9" }) {
            // 千分位逗號：「1,200蚊」係 1200 唔係 200；畸形分組（1,23）回 nil。
            if chars.contains(",") {
                let groups = String(chars).split(separator: ",", omittingEmptySubsequences: false)
                guard groups.count >= 2, (1 ... 3).contains(groups[0].count),
                      groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
            }
            return Decimal(string: String(chars.filter { $0 >= "0" && $0 <= "9" }))
        }
        if let value = chineseNumeralValue(chars) {
            return Decimal(value)
        }
        return nil
    }

    /// 中文數字解析：「六十」→ 60、「一百」→ 100、「一萬二千三百四十五」→ 12345。
    /// 「十」／「百」前面冇數字嗰陣當 1（「十」→ 10）；「兩」當 2；「廿」20、「卅」30。
    /// 口語省略位：尾數單字跟喺百／千／萬／億後面，省略咗下一級單位，
    /// 「三百五」→ 350、「千二」→ 1200、「萬五」→ 15000（「三百零五」寫明零 → 305）。
    /// 格式唔啱（重複單位「一百百」、連續數字「三五」、重複大單位「一億億」）
    /// 或者大到離譜（> 9e13 元）回 nil，唔好亂估同溢出。
    private static func chineseNumeralValue(_ chars: [Character]) -> Int? {
        let cap = 90_000_000_000_000
        // 口語省略位：尾字係單一非零數字、尾二係百以上單位。
        if chars.count >= 2,
           let lastDigit = singleChineseDigit(chars[chars.count - 1]), lastDigit > 0,
           let place = chineseUnitPlace(chars[chars.count - 2]), place >= 100,
           let base = chineseNumeralValue(Array(chars.dropLast())) {
            let value = base + lastDigit * (place / 10)
            return value <= cap ? value : nil
        }
        var total = 0
        var section = 0
        var current = 0
        var sawValue = false
        var previousWasASCIIDigit = false
        var previousChineseDigit: Int? = nil
        var lastSmallPlace: Int? = nil
        var lastBigPlace: Int? = nil
        for ch in chars {
            if let digit = singleChineseDigit(ch) {
                // 連續中文數字（「三五」）唔係合法寫法；「零五」嘅零係佔位，例外。
                if let previous = previousChineseDigit, previous != 0 {
                    return nil
                }
                let isASCII = ch >= "0" && ch <= "9"
                if previousWasASCIIDigit && isASCII {
                    current = current * 10 + digit
                } else if previousWasASCIIDigit && !isASCII {
                    return nil
                } else {
                    current = digit
                }
                previousWasASCIIDigit = isASCII
                previousChineseDigit = isASCII ? nil : digit
                sawValue = true
                continue
            }
            previousWasASCIIDigit = false
            previousChineseDigit = nil
            if ch == "廿" || ch == "卅" {
                guard current == 0 else { return nil }
                if let last = lastSmallPlace, last <= 10 {
                    return nil
                }
                lastSmallPlace = 10
                section += ch == "廿" ? 20 : 30
                sawValue = true
            } else if let place = chineseUnitPlace(ch), place <= 1000 {
                if let last = lastSmallPlace, place >= last {
                    return nil
                }
                lastSmallPlace = place
                section += (current == 0 ? 1 : current) * place
                current = 0
                sawValue = true
            } else if let place = chineseUnitPlace(ch) {
                // 萬／億：同級重複（「一億億」）唔合法；升級（「二萬億」）
                // 就將之前累積嘅成個數乘上去。
                if lastBigPlace == place {
                    return nil
                }
                if let last = lastBigPlace, place > last {
                    total = (total + section + current) * place
                } else {
                    let sectionValue = section + current
                    total += (sectionValue == 0 ? 1 : sectionValue) * place
                }
                lastBigPlace = place
                lastSmallPlace = nil
                section = 0
                current = 0
                sawValue = true
            } else {
                return nil
            }
            if total > cap || section > cap {
                return nil
            }
        }
        guard sawValue else { return nil }
        let value = total + section + current
        return value <= cap ? value : nil
    }

    /// 俾捷徑直接入帳用：按商戶名同附加文字推斷分類。
    static func category(merchant: String, message: String) -> ExpenseCategory {
        // Round65：簡體商戶／訊息（药店／理发店／冰箱）先正規化，
        // 分類表嘅繁體香港用詞（藥房／理髮店／雪櫃）先認到。
        return classify(
            merchant: normalizingSimplifiedChinese(merchant),
            messageLower: normalizingSimplifiedChinese(message).lowercased())
    }

    /// 俾捷徑直接入帳用：文字係咪似收入（收款／退款／入賬）。
    static func looksLikeIncome(_ text: String) -> Bool {
        let lower = normalizingSimplifiedChinese(text).lowercased()
        // CI 修復：FPS 商戶付款（轉數快付款＋收款人）
        // 唔係收入，收款人只係標籤。
        if isFPSMerchantPayment(lower) {
            return false
        }
        // Round66：交易生命週期——作廢／凍結解除／處理中
        // 錢冇郁唔係收入、拒付撤銷重新扣賬同沖正／拒付
        // 手續費係支出；沖正／拒付入賬／部分退款先係收入。
        if isTransactionLifecycleNotice(lower)
            || isChargebackRedebit(lower)
            || (containsAny(lower, ["沖正", "拒付", "chargeback",
                                    "reversal"])
                && containsAny(lower, ["手續費", "服務費", "fee"])) {
            return false
        }
        if containsAny(lower, lifecycleIncomeKeywords) {
            return true
        }
        // Round60：錢包增值提現朋友轉帳唔係收入；消費券
        // 派發／回贈入錢包先係收入，排最前唔俾消費字眼搶。
        if let eWallet = eWalletKind(in: lower) {
            switch eWallet {
            case .voucherIncome, .walletIncome:
                return true
            case .topUp, .withdraw, .friendTransfer, .fee:
                return containsAny(lower, ["退款", "退回", "回贈", "refund"])
            }
        }
        // Round62：便利店代繳／點數卡／藥房配藥／藥妝
        // 開支唔係收入，退款先係收入。
        if conveniencePharmacyCategory(
            merchantLower: lower, in: lower) != nil {
            return containsAny(lower, ["退款", "退回", "回贈", "refund"])
        }
        // Round63：洗衣／寄件／家居維修開支唔係收入，
        // 退款先係收入。
        if lifeServiceCategory(
            merchantLower: lower, in: lower) != nil {
            return containsAny(lower, ["退款", "退回", "回贈", "refund"])
        }
        // Round64：修鞋改衫／維修／曬相開支唔係收
        // 入，退款先係收入。
        if dailyRepairCategory(
            merchantLower: lower, in: lower) != nil {
            return containsAny(lower, ["退款", "退回", "回贈", "refund"])
        }
        // Round24：投資費用／買賣本金唔係收入——「證券佣金」
        // 有「佣金」、「孖展利息」有「利息」、新股退款有「退款」，
        // 唔排除嘅話捷徑金額 fallback 會全部當收入。股息／
        // 派息照舊係收入。
        if let kind = investmentKind(in: lower), kind != .income {
            return false
        }
        // Round25：婚禮開支唔係收入——裸「禮金／人情／婚宴
        // 訂金」捷徑 fallback 唔可以當收入；禮金收入／收到
        // 人情／訂金退款先係收入。
        if weddingKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round26：育兒開支唔係收入——裸「陪月費／託嬰費／
        // 奶粉」捷徑 fallback 唔可以當收入；生育津貼／新生
        // 嬰兒獎勵金／退款先係收入。
        if babyKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round27：裝修開支唔係收入——裸「裝修訂金／泥水費／
        // 室內設計費」捷徑 fallback 唔可以當收入；裝修津貼／
        // 資助／退款先係收入。
        if renovationKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round28：退休供款保費／歡送宴／強積金提取唔係
        // 收入——裸「年金保費／自願性供款／強積金提取」
        // 捷徑 fallback 唔可以當收入；退休金／長俸／年金
        // 派發／退款先係收入。
        if let retirement = retirementKind(in: lower),
           retirement != .income, retirement != .otherIncome,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round29：緊急基金存入／提取／捐款唔係收入——裸
        // 「存入緊急基金／緊急基金提取」捷徑 fallback 唔可以
        // 當收入（存入字眼會中收入表）；緊急援助金／基金
        // 利息／退款先係收入。
        if let emergency = emergencyFundKind(in: lower),
           emergency != .aidIncome, emergency != .interestIncome,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round30：還卡數／貸款供款／財務費用唔係收入——
        // 裸「循環利息／貸款利息」有「利息」字眼，捷徑
        // fallback 唔可以當收入；朋友還錢／還款回贈／
        // 費用退款先係收入。
        if let debt = debtKind(in: lower), debt != .income,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round31：捐款／月捐／助養唔係收入——裸「公益金
        // 月捐」捷徑 fallback 唔可以當收入；收到捐款／
        // 籌款收入／捐款退款先係收入。
        if charityKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round32：入貨／檔租／副業開支唔係收入——裸
        // 「入貨成本」捷徑 fallback 唔可以當收入；副業
        // 收入／廣告收益／入貨退款先係收入。
        if sideHustleKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round35：院舍月費／社區照顧券自付額唔係收入——
        // 裸「護老開支」捷徑 fallback 唔可以當收入；院舍
        // 按金退回／院舍費退款先係收入。排喺搬屋守衛之前，
        // 院舍按金唔俾裸「按金」判錯。
        if elderlyCareKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round36：外傭月薪／膳食津貼／長期服務金唔係
        // 收入——裸「外傭月薪」有「月薪」薪金字眼，捷徑
        // fallback 唔可以當自己份糧；中介費／機票退款
        // 先係收入。
        if domesticHelperKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round37：學校雜費／學校債券／家教會費唔係
        // 收入——裸「學校債券」捷徑 fallback 唔可以當
        // 投資收入；學校債券退款／學生津貼／持續進修
        // 基金資助先係收入。
        if schoolKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round38：殯儀費／龕位費／帛金唔係收入——裸
        // 「帛金／殯儀費」捷徑 fallback 唔可以當收入；
        // 收到帛金／殯儀費退款／殮葬費津貼先係收入。
        if funeralKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round39：律師費／訴訟費／法庭罰款唔係收入——
        // 裸「法律顧問費」有「顧問費」自由工作字眼，捷
        // 徑 fallback 唔可以當收入；賠償金／和解金／律
        // 師費退款／保釋金退回先係收入。
        if legalKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round40：保費／續保／保險公司名唔係收入——裸
        // 「友邦／保費」捷徑 fallback 唔可以當收入；保險
        // 賠償／理賠／保費退款／退保金／保險代理佣金先
        // 係收入。
        if insuranceKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round41：健身月費／瑜伽堂／私人教練費唔係收入
        // ——裸「Pure Yoga／健身月費」捷徑 fallback 唔可
        // 以當收入；會籍退款／教練收入／健身津貼先係收入。
        if fitnessKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round42：工作坊費／興趣堂費／營地費唔係收入
        // ——裸「陶藝工作坊／鋼琴堂」捷徑 fallback 唔可
        // 以當收入；工作坊退款／導師收入／興趣津貼先係
        // 收入。
        if hobbyKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round43：餐費／外賣／茶餐廳開支唔係收入——裸
        // 「太興／餐費／外賣」捷徑 fallback 唔可以當收
        // 入；餐飲退款／廚師收入／餐飲津貼先係收入。
        if diningKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round44：買餸／超市街市開支唔係收入——裸
        // 「百佳／買餸／菜檔」捷徑 fallback 唔可以當收
        // 入；超市退款／超市收入／買餸津貼先係收入。
        if groceryKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round45：車費／月票／港鐵巴士開支唔係收入——
        // 裸「港鐵／車費／月票」捷徑 fallback 唔可以當收
        // 入；車費退款／交通補貼／司機收入先係收入。
        if transportKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round46：電費／寬頻／電話費開支唔係收入——
        // 裸「中電／電費／寬頻」捷徑 fallback 唔可以當
        // 收入；電費退款／電費補貼／按金退回先係收入。
        if utilitiesKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round47：購物／網購／買衫開支唔係收入——裸
        // 「崇光／網購／買衫」捷徑 fallback 唔可以當
        // 收入；購物退款／退貨／購物津貼先係收入。
        if shoppingKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round48：戲飛／演唱會門票／主題公園／課
        // 金開支唔係收入——裸「英皇戲院／演唱會門
        // 票／課金」捷徑 fallback 唔可以當收入；戲
        // 院退款／中獎派彩／娛樂津貼先係收入。
        if entertainmentKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round49：剪髮／facial／美甲／脫毛開支唔
        // 係收入——裸「剪髮／美容療程／Sephora」捷
        // 徑 fallback 唔可以當收入；美容退款／美容
        // 津貼先係收入。
        if beautyKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round50：睇醫生／診金／藥費／牙醫開支唔
        // 係收入——裸「睇醫生／診金／藥費」捷徑
        // fallback 唔可以當收入；醫療退款／醫療津
        // 貼先係收入。
        if medicalKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round51：寵物開支／毛孩／貓糧／獸醫開支
        // 唔係收入——裸「寵物開支／貓糧／獸醫」捷徑
        // fallback 唔可以當收入；寵物退款／寵物津貼
        // 先係收入。
        if petKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round52：利是／聚會／派對／送禮開支唔係
        // 收入——裸「利是／聚餐／生日禮物」捷徑
        // fallback 唔可以當收入；收利是／聚會退款
        // ／社交津貼先係收入。
        if socialKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round53：教育開支／網課／培訓費／教材費唔
        // 係收入——裸「網課／培訓費／進修費」捷徑
        // fallback 唔可以當收入；課程退款／教育津
        // 貼先係收入。
        if educationKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round54：旅行開支／機票／酒店／旅行團唔
        // 係收入——裸「旅行開支／機票／酒店費」捷
        // 徑 fallback 唔可以當收入；機票酒店退款／
        // 旅遊津貼先係收入。
        if travelKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round55：訂閱費／Netflix／iCloud／自動續
        // 訂唔係收入——裸「訂閱費／Netflix」捷徑
        // fallback 唔可以當收入；訂閱退款／訂閱津貼
        // 先係收入。
        if subscriptionKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round56：租金／交租／公屋租金唔係收入——裸
        // 「租金／交租」捷徑 fallback 唔可以當收入；租
        // 金退款／收租／租金津貼先係收入。
        if rentKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round57：人工成本／薪金支出／招聘費唔係收
        // 入——裸「人工成本」捷徑 fallback 唔可以當
        // 收入；薪金花紅日薪職津先係收入。Round58
        // sweep：人工成本／招聘費回贈係支出退回收入。
        if salaryKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // GH336：平台佣金／平台抽佣係 gig 營運開支、
        // 寄賣佣金係副業開支，裸「佣金」收入詞唔可以
        // 將捷徑 fallback title 當收入（同平台抽佣
        // 既有規格一致）；佣金退款先係收入。
        if containsAny(lower, ["平台佣金", "平台抽佣",
                               "寄賣佣金"]),
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round58：信用卡年費利息簽帳還款預借現金唔
        // 係收入——裸「信用卡利息」有「利息」字眼，
        // 捷徑 fallback 唔可以當收入；現金回贈／年
        // 費退回／費用退款先係收入。
        if let creditCard = creditCardKind(in: lower),
           creditCard != .income,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round59：銀行收費／FPS轉帳唔係收入——裸
        // 「低結餘費／轉數快轉帳」捷徑 fallback 唔可以
        // 當收入；入票／利息／銀行回贈先係收入。
        if let bankFees = bankFeesKind(in: lower),
           bankFees == .fee || bankFees == .fpsTransfer,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round33：搬屋費／倉租／租金按金唔係收入——裸
        // 「地產佣金」有「佣金」薪金字眼，捷徑 fallback
        // 唔可以當收入；按金退回／收到租客按金先係收入。
        if movingKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Round34：簽證費／移民顧問費唔係收入——裸「移民
        // 顧問費」有「顧問費」自由工作字眼，捷徑 fallback
        // 唔可以當收入；簽證費退款先係收入。
        if immigrationKind(in: lower) == .expense,
           !containsAny(lower, ["退款", "退回", "回贈", "refund"]) {
            return false
        }
        // Parser round9：結單 CR 後綴係收入、DR 後綴
        // 唔係收入（退款字眼上面已判，唔入呢度）。
        if lower.range(of: #"[0-9]\s*cr(?![a-z])"#,
                       options: .regularExpression) != nil {
            return true
        }
        if lower.range(of: #"[0-9]\s*dr(?![a-z])"#,
                       options: .regularExpression) != nil {
            return false
        }
        return containsAny(lower, incomeKeywords)
    }

    /// 商戶／訊息係咪已知消費商戶（外賣平台或者商戶分類表入面嘅商戶）。
    /// 俾 parse() 同捷徑金額直接入帳共用：已知消費商戶方向唔肯定嗰陣
    /// 當支出，唔當轉賬。
    static func isKnownExpenseMerchant(merchant: String, message: String) -> Bool {
        let lower = normalizingSimplifiedChinese(message).lowercased()
        let merchantLower = normalizingSimplifiedChinese(merchant).lowercased()
        // CI355：回贈／退回商戶唔係消費商戶（植村秀回
        // 贈／賀禮退回／學費回贈），退款費／退貨費先係
        // 支出；供應商存入／到帳／轉入（場地租用存入）
        // 係供應商收入，唔係消費商戶。
        if containsAny(merchantLower, ["回贈", "退回"]),
           !containsAny(merchantLower, ["回贈費", "退回費"]) {
            return false
        }
        if containsAny(merchantLower, ["存入", "到帳", "到賬", "轉入"]),
           !containsAny(merchantLower, ["緊急基金", "存入緊急"]) {
            return false
        }
        // Round62：便利店增值八達通係轉賬唔係消費商戶；
        // 代繳／點數卡／藥房配藥／藥妝係支出商戶，
        // 退款商戶唔係。
        if isOctopusTopUp(merchant: merchant, message: message) {
            return false
        }
        if conveniencePharmacyCategory(
            merchantLower: merchantLower, in: lower) != nil {
            return !containsAny(merchantLower + lower,
                                ["退款", "退回", "refund"])
        }
        // Round63：洗衣／寄件／家居維修係支出商戶，
        // 退款商戶唔係。
        if lifeServiceCategory(
            merchantLower: merchantLower, in: lower) != nil {
            return !containsAny(merchantLower + lower,
                                ["退款", "退回", "refund"])
        }
        // Round64：街坊維修小服務係支出商戶，退款
        // 商戶唔係。
        if dailyRepairCategory(
            merchantLower: merchantLower, in: lower) != nil {
            return !containsAny(merchantLower + lower,
                                ["退款", "退回", "refund"])
        }
        // Round60：錢包增值提現朋友轉帳／消費券回贈商戶
        // 唔係消費商戶；錢包付款零售商戶唔入 eWalletKind。
        if let eWallet = eWalletKind(
            in: merchantLower, merchantLower: merchantLower) {
            // Round61 sweep：增值提現手續費商戶係支出
            // 商戶，其餘錢包商戶唔係。
            return eWallet == .fee
        }
        // Round66：沖正／拒付入賬／部分退款／作廢／凍結
        // 解除商戶唔係消費商戶，捷徑 fallback 唔好當支出；
        // 拒付撤銷重新扣賬同手續費先係支出。
        let lifecycleText = merchantLower + " " + lower
        if isChargebackRedebit(lifecycleText)
            || (containsAny(lifecycleText, ["沖正", "拒付",
                                            "chargeback", "reversal"])
                && containsAny(lifecycleText, ["手續費", "服務費",
                                               "fee"])) {
            return true
        }
        if containsAny(lifecycleText, lifecycleIncomeKeywords)
            || isTransactionLifecycleNotice(lifecycleText) {
            return false
        }
        // Round23：收租／租金收入／按揭回贈係業主收入，唔係
        // 消費商戶——唔排除嘅話捷徑金額 fallback 會將收租當
        // 支出，按揭回贈亦會俾「按揭」判做支出商戶。
        if containsAny(merchantLower,
                       rentalIncomeKeywords + mortgageCashbackKeywords) {
            return false
        }
        // Round24：投資收入／買賣本金商戶唔係消費商戶；投資
        // 費用商戶（證券佣金／存倉費）先係支出商戶，方向唔
        // 肯定嗰陣當支出唔當轉賬。
        if containsAny(merchantLower, investmentFeeKeywords) {
            return true
        }
        if containsAny(merchantLower, investmentIncomeKeywords
                       + investmentBuyKeywords + investmentSellKeywords) {
            return false
        }
        // Round25：禮金收入／收到人情商戶唔係消費商戶；婚宴
        // 訂金／過大禮／人情等婚禮開支商戶係支出商戶，方向
        // 唔肯定嗰陣當支出唔當轉賬。
        if containsAny(merchantLower, weddingIncomeKeywords) {
            return false
        }
        if containsAny(merchantLower, weddingExpenseKeywords) {
            return true
        }
        // Round26：生育津貼商戶唔係消費商戶；陪月／託嬰／
        // 產檢／奶粉等育兒開支商戶係支出商戶，方向唔肯定
        // 嗰陣當支出唔當轉賬。
        if containsAny(merchantLower, babyIncomeKeywords) {
            return false
        }
        if babyKind(in: merchantLower, merchantLower: merchantLower) == .expense {
            return true
        }
        // Round27：裝修津貼／資助商戶唔係消費商戶；裝修／
        // 泥水／翻新等工程商戶係支出商戶，方向唔肯定嗰陣
        // 當支出唔當轉賬。
        if containsAny(merchantLower, renovationIncomeKeywords) {
            return false
        }
        if renovationKind(in: merchantLower, merchantLower: merchantLower) == .expense {
            return true
        }
        // Round28：退休金／年金派發／強積金提取商戶唔係
        // 消費商戶；年金保費／自願性供款／歡送宴商戶係
        // 支出商戶，方向唔肯定嗰陣當支出唔當轉賬。
        if let retirement = retirementKind(
            in: merchantLower, merchantLower: merchantLower) {
            return retirement == .expense || retirement == .social
        }
        // Round29：緊急基金存入／提取／援助／利息商戶唔係
        // 消費商戶；捐款俾緊急基金商戶先係支出商戶，方向
        // 唔肯定嗰陣當支出唔當轉賬。
        if let emergency = emergencyFundKind(
            in: merchantLower, merchantLower: merchantLower) {
            return emergency == .donation
        }
        // Round30：貸款供款／財務費用商戶係支出商戶；
        // 還卡數／結餘轉戶／朋友還錢唔係消費商戶。
        if let debt = debtKind(
            in: merchantLower, merchantLower: merchantLower) {
            return debt == .loanExpense || debt == .feeExpense
        }
        // Round31：捐款／月捐／機構商戶係支出商戶；收到
        // 捐款／籌款收入唔係消費商戶。
        if let charity = charityKind(
            in: merchantLower, merchantLower: merchantLower) {
            return charity == .expense
        }
        // Round32：入貨／檔租商戶係支出商戶；副業收入／
        // 廣告收益／補習收入唔係消費商戶。
        if let sideHustle = sideHustleKind(
            in: merchantLower, merchantLower: merchantLower) {
            return sideHustle == .expense
        }
        // Round35：院舍／社區照顧／暫託商戶係支出商戶；
        // 院舍按金退回／院舍費退款唔係消費商戶。排喺搬屋
        // 之前，院舍按金商戶唔俾裸「按金」判錯方向。
        if let elderlyCare = elderlyCareKind(
            in: merchantLower, merchantLower: merchantLower) {
            return elderlyCare == .expense
        }
        // Round36：外傭月薪／中介費／保險商戶係支出商戶；
        // 中介費／機票退款唔係消費商戶。排喺移民之前，
        // 外傭簽證費商戶唔俾移民表判錯方向。
        if let domesticHelper = domesticHelperKind(
            in: merchantLower, merchantLower: merchantLower) {
            return domesticHelper == .expense
        }
        // Round37：學校雜費／學校債券／家教會費商戶係
        // 支出商戶；學校債券退款／學生津貼／學校薪金
        // （教師收入）唔係消費商戶。排喺搬屋之前，學校
        // 按金商戶唔俾裸「按金」判錯方向。
        if let school = schoolKind(
            in: merchantLower, merchantLower: merchantLower) {
            return school == .expense
        }
        if containsAny(merchantLower, schoolSalaryKeywords) {
            return false
        }
        // Round38：殯儀費／龕位費／帛金商戶係支出商戶；
        // 收到帛金／殯儀費退款／殮葬費津貼／殯儀館薪金
        // （員工收入）唔係消費商戶。
        if let funeral = funeralKind(
            in: merchantLower, merchantLower: merchantLower) {
            return funeral == .expense
        }
        if containsAny(merchantLower, funeralSalaryKeywords) {
            return false
        }
        // Round38：殯儀館收到殯儀費／家屬收到帛金已入
        // 賬係供應商／家屬收入，funeralKind 回 nil 之後
        // 唔好跌落商戶表「殯儀／帛金」字眼判做支出商
        // 戶，捷徑 fallback 會當俾出去嘅支出（跟學校供
        // 應商守衛一致）。
        if containsAny(merchantLower, funeralExpenseKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳", "到账",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round38 compile sweep 修 Round37：學校收到雜費／
        // 家教會費已入賬係供應商收入，schoolKind 回 nil
        // 之後以前跌落商戶表「學校」字眼判做支出商戶，
        // 捷徑 fallback 會當家長支出。
        if containsAny(merchantLower, schoolExpenseKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳", "到账",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round39：律師費／訴訟費／法庭費商戶係支出商
        // 戶；賠償金／和解金／律師費退款／律師薪金（員
        // 工收入）唔係消費商戶。
        if let legal = legalKind(
            in: merchantLower, merchantLower: merchantLower) {
            return legal == .expense
        }
        if containsAny(merchantLower, legalSalaryKeywords) {
            return false
        }
        // Round39：律師樓收到律師費已入賬係供應商收入，
        // legalKind 回 nil 之後唔好跌落商戶表「律師費」
        // 字眼判做支出商戶（跟學校／喪禮供應商守衛）。
        if containsAny(merchantLower, legalExpenseKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳", "到账",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round40：保費／保險公司商戶係支出商戶；保險
        // 賠償／理賠／保費退款／退保金／保險代理佣金
        // （員工／代理收入）唔係消費商戶。
        if let insurance = insuranceKind(
            in: merchantLower, merchantLower: merchantLower) {
            return insurance == .expense
        }
        if containsAny(merchantLower, insuranceSalaryKeywords) {
            return false
        }
        // Round40：保險公司收到保費已入賬係供應商收入，
        // insuranceKind 判做收入之後唔好跌落商戶表「保
        // 險／保費」字眼判做支出商戶（跟法律供應商守衛
        // 一致；裸「入賬」都算）。
        if containsAny(merchantLower, insuranceExpenseKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳", "到账",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round41：健身／瑜伽／康文署場地商戶係支出商戶；
        // 會籍退款／教練收入／健身津貼唔係消費商戶。
        if let fitness = fitnessKind(
            in: merchantLower, merchantLower: merchantLower) {
            return fitness == .expense
        }
        if containsAny(merchantLower, fitnessSalaryKeywords) {
            return false
        }
        // Round41：健身中心收到月費已入賬係供應商收入，
        // fitnessKind 判做收入之後唔好跌落商戶表「健身
        // 中心」字眼判做支出商戶（跟保險供應商守衛一致；
        // 裸「入賬」都算）。
        if containsAny(merchantLower, fitnessExpenseKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round42：工作坊／興趣堂／營地門票商戶係支出
        // 商戶；工作坊退款／導師收入／興趣津貼唔係消費
        // 商戶。
        if let hobby = hobbyKind(
            in: merchantLower, merchantLower: merchantLower) {
            return hobby == .expense
        }
        if containsAny(merchantLower, hobbySalaryKeywords) {
            return false
        }
        // Round42：工作坊收到堂費已入賬／存入／到帳／
        // 轉入係供應商收入，hobbyKind 判做收入之後唔好
        // 跌落商戶表「工作坊」字眼判做支出商戶（跟健身
        // 供應商守衛一致；裸「入賬」都算）。
        if containsAny(merchantLower, hobbyExpenseKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round43：茶餐廳／大排檔／餐費商戶係支出商戶；
        // 餐飲退款／廚師收入／餐飲津貼唔係消費商戶。
        if let dining = diningKind(
            in: merchantLower, merchantLower: merchantLower) {
            return dining == .expense
        }
        if containsAny(merchantLower, diningSalaryKeywords) {
            return false
        }
        // Round43：餐廳收到餐費已入賬／存入／到帳／轉
        // 入係供應商收入，diningKind 判做收入之後唔好
        // 跌落商戶表「餐廳／餐費」字眼判做支出商戶（跟
        // 興趣供應商守衛一致；裸「入賬」都算）。
        if containsAny(merchantLower, diningExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round44：超市街市菜檔買餸商戶係支出商戶；超
        // 市退款／超市收入／買餸津貼唔係消費商戶。
        if let grocery = groceryKind(
            in: merchantLower, merchantLower: merchantLower) {
            return grocery == .expense
        }
        if containsAny(merchantLower, grocerySalaryKeywords) {
            return false
        }
        // Round44：街市檔主收到買餸錢已入賬／存入／到
        // 帳／轉入係供應商收入，groceryKind 判做收入之
        // 後唔好跌落商戶表「街市／買餸」字眼判做支出商
        // 戶（跟餐飲供應商守衛一致；裸「入賬」都算）。
        if containsAny(merchantLower, groceryExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round45：港鐵巴士的士車費月票商戶係支出商戶；
        // 車費退款／交通補貼／司機收入唔係消費商戶。
        if let transport = transportKind(
            in: merchantLower, merchantLower: merchantLower) {
            return transport == .expense
        }
        if containsAny(merchantLower, transportSalaryKeywords) {
            return false
        }
        // Round45：營運商收到車費已入賬／存入／到帳／轉
        // 入係供應商收入，transportKind 判做收入之後唔
        // 好跌落商戶表「港鐵／車費」字眼判做支出商戶
        // （跟買餸供應商守衛一致；裸「入賬」都算）。
        if containsAny(merchantLower, transportExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round46：中電港燈煤氣水務寬頻電話商戶係支出
        // 商戶；電費退款／電費補貼／員工薪金唔係消費
        // 商戶。
        if let utilities = utilitiesKind(
            in: merchantLower, merchantLower: merchantLower) {
            return utilities == .expense
        }
        if containsAny(merchantLower, utilitiesSalaryKeywords) {
            return false
        }
        // Round46：供應商收到電費已入賬／存入／到帳／
        // 轉入係供應商收入，utilitiesKind 判做收入之
        // 後唔好跌落商戶表「中電／電費」字眼判做支出
        // 商戶（跟交通供應商守衛一致；裸「入賬」都
        // 算）。
        if containsAny(merchantLower, utilitiesExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round47：崇光京東網購買衫化妝品商戶係支出商
        // 戶；購物退款／退貨／購物津貼／售貨員薪金唔
        // 係消費商戶。
        if let shopping = shoppingKind(
            in: merchantLower, merchantLower: merchantLower) {
            return shopping == .expense
        }
        if containsAny(merchantLower, shoppingSalaryKeywords) {
            return false
        }
        // Round47：商戶收到購物已入賬／存入／到帳／轉
        // 入係商戶收入，shoppingKind 判做收入之後唔好
        // 跌落商戶表「崇光／購物」字眼判做支出商戶
        // （跟水電供應商守衛一致；裸「入賬」都算）。
        if containsAny(merchantLower, shoppingExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round48：英皇戲院／演唱會門票／主題公園
        // ／課金商戶係支出商戶；戲院退款／中獎派彩
        // ／娛樂津貼／售票員薪金唔係消費商戶。
        if let entertainment = entertainmentKind(
            in: merchantLower, merchantLower: merchantLower) {
            return entertainment == .expense
        }
        if containsAny(merchantLower, entertainmentSalaryKeywords) {
            return false
        }
        // Round48：場館收到門票已入賬／存入／到帳
        // ／轉入係供應商收入，entertainmentKind 判
        // 做收入之後唔好跌落商戶表「戲院／門票」字
        // 眼判做支出商戶（跟購物供應商守衛一致；裸
        // 「入賬」都算）。
        if containsAny(merchantLower, entertainmentExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round49：美容院／剪髮／facial／美甲商戶
        // 係支出商戶；美容退款／美容津貼／美容師薪
        // 金唔係消費商戶。
        if let beauty = beautyKind(
            in: merchantLower, merchantLower: merchantLower) {
            return beauty == .expense
        }
        if containsAny(merchantLower, beautySalaryKeywords) {
            return false
        }
        // Round49：美容院收到療程已入賬／存入／到
        // 帳／轉入係供應商收入，beautyKind 判做收
        // 入之後唔好跌落商戶表「美容／剪髮」字眼判
        // 做支出商戶（跟娛樂供應商守衛一致；裸「入
        // 賬」都算）。
        if containsAny(merchantLower, beautyExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round50：醫院／診所／睇醫生／診金商戶係
        // 支出商戶；醫療退款／醫療津貼／醫生薪金唔
        // 係消費商戶。
        if let medical = medicalKind(
            in: merchantLower, merchantLower: merchantLower) {
            return medical == .expense
        }
        if containsAny(merchantLower, medicalSalaryKeywords) {
            return false
        }
        // Round50：診所收到診金已入賬／存入／到帳
        // ／轉入係供應商收入，medicalKind 判做收入
        // 之後唔好跌落商戶表「診所／診金」字眼判做
        // 支出商戶（跟美容供應商守衛一致；裸「入
        // 賬」都算）。
        if containsAny(merchantLower, medicalExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round51：寵物店／獸醫／貓糧商戶係支出商
        // 戶；寵物退款／寵物津貼／獸醫薪金唔係消費
        // 商戶。
        if let pet = petKind(
            in: merchantLower, merchantLower: merchantLower) {
            return pet == .expense
        }
        if containsAny(merchantLower, petSalaryKeywords) {
            return false
        }
        // Round51：寵物店收到貓糧已入賬／存入／到
        // 帳／轉入係供應商收入，petKind 判做收入之
        // 後唔好跌落商戶表「寵物／貓糧」字眼判做支
        // 出商戶（跟醫療供應商守衛一致；裸「入賬」
        // 都算）。
        if containsAny(merchantLower, petExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round52：利是／聚會／聚餐／派對商戶係支
        // 出商戶；收利是／聚會退款／社交津貼唔係消
        // 費商戶。
        if let social = socialKind(
            in: merchantLower, merchantLower: merchantLower) {
            return social == .expense
        }
        if containsAny(merchantLower, socialSalaryKeywords) {
            return false
        }
        // Round52：場地收到聚會費已入賬／存入／到
        // 帳／轉入係供應商收入，socialKind 判做收
        // 入之後唔好跌落商戶表「聚會／利是」字眼判
        // 做支出商戶（跟寵物供應商守衛一致；裸「入
        // 賬」都算）。
        if containsAny(merchantLower, socialExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round53：教育開支／網課／培訓費／教材商戶
        // 係支出商戶；課程退款／教育津貼唔係消費商
        // 戶。
        if let education = educationKind(
            in: merchantLower, merchantLower: merchantLower) {
            return education == .expense
        }
        if containsAny(merchantLower, educationSalaryKeywords) {
            return false
        }
        // Round53：培訓中心收到課程費已入賬／存入／
        // 到帳／轉入係供應商收入，educationKind 判
        // 做收入之後唔好跌落商戶表「課程／教育」字
        // 眼判做支出商戶（跟社交供應商守衛一致；裸
        // 「入賬」都算）。
        if containsAny(merchantLower, educationExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round54：旅行開支／機票／酒店／旅行團商
        // 戶係支出商戶；機票酒店退款／旅遊津貼唔係
        // 消費商戶。
        if let travel = travelKind(
            in: merchantLower, merchantLower: merchantLower) {
            return travel == .expense
        }
        if containsAny(merchantLower, travelSalaryKeywords) {
            return false
        }
        // Round54：酒店旅行社收到訂房旅行團費已入
        // 賬／存入／到帳／轉入係供應商收入，
        // travelKind 判做收入之後唔好跌落商戶表
        // 「酒店／旅行」字眼判做支出商戶（跟教育供
        // 應商守衛一致；裸「入賬」都算）。
        if containsAny(merchantLower, travelExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round55：訂閱費／Netflix／iCloud 商戶係支
        // 出商戶；訂閱退款／訂閱津貼唔係消費商戶。
        if let subscription = subscriptionKind(
            in: merchantLower, merchantLower: merchantLower) {
            return subscription == .expense
        }
        if containsAny(merchantLower, subscriptionSalaryKeywords) {
            return false
        }
        // Round55：平台收到訂閱費已入賬／存入／到帳
        // ／轉入係供應商收入，subscriptionKind 判做
        // 收入之後唔好跌落商戶表「訂閱／Netflix」字
        // 眼判做支出商戶（跟旅行供應商守衛一致；裸
        // 「入賬」都算）。
        if containsAny(merchantLower, subscriptionExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round56：租金／交租／公屋租金商戶係支出商
        // 戶；租金退款／收租／租金津貼唔係消費商戶。
        if let rent = rentKind(
            in: merchantLower, merchantLower: merchantLower) {
            return rent == .expense
        }
        if containsAny(merchantLower, rentSalaryKeywords) {
            return false
        }
        // Round56：業主收到租金已入賬／存入／到帳／轉
        // 入係供應商收入，rentKind 判做收入之後唔好跌
        // 落商戶表「租金」字眼判做支出商戶（跟訂閱供
        // 應商守衛一致；裸「入賬」都算）。
        if containsAny(merchantLower, rentExpenseAllKeywords),
           containsAny(merchantLower, ["已入賬", "已入帳", "入賬",
                                       "入帳", "到賬", "到帳",
                                       "存入", "轉入", "收到",
                                       "收款", "credited", "received"]),
           !containsAny(merchantLower, ["已付款", "付款成功",
                                        "已扣賬", "已扣款"]) {
            return false
        }
        // Round57：人工成本／招聘費商戶係支出商戶；
        // 薪金花紅日薪職津唔係消費商戶，捷徑 fallback
        // 唔可以當支出。
        if let salary = salaryKind(
            in: merchantLower, merchantLower: merchantLower) {
            return salary == .expense
        }
        // Round58：簽帳年費財務費用分期商戶係支出商
        // 戶；現金回贈還款預借現金積分兌換唔係消費
        // 商戶，捷徑 fallback 唔可以當支出。
        if let creditCard = creditCardKind(
            in: merchantLower, merchantLower: merchantLower) {
            return creditCard == .spending || creditCard == .fee
                || creditCard == .installment
        }
        // Round59：銀行收費商戶係支出商戶；FPS轉帳入
        // 票利息回贈唔係消費商戶，捷徑 fallback 唔可
        // 以當支出。
        if let bankFees = bankFeesKind(
            in: merchantLower, merchantLower: merchantLower) {
            return bankFees == .fee
        }
        // Round33：搬屋公司／迷你倉／租金按金商戶係支出
        // 商戶；按金退回／收到租客按金唔係消費商戶。
        if let moving = movingKind(
            in: merchantLower, merchantLower: merchantLower) {
            return moving == .expense
        }
        // Round34：簽證／護照／移民顧問商戶係支出商戶；
        // 簽證費退款唔係消費商戶。
        if let immigration = immigrationKind(
            in: merchantLower, merchantLower: merchantLower) {
            return immigration == .expense
        }
        return containsAny(lower, foodDeliveryMerchantKeywords)
            || containsAny(merchantLower, foodDeliveryMerchantKeywords)
            || containsAny(merchantLower, knownExpenseMerchantKeywords)
    }

    /// 文字有冇強轉賬字眼：轉賬成功／轉帳成功／還款／增值去戶口
    /// （包括八達通增值）。淨係「轉賬」／「轉帳」／「增值」唔算。
    /// 「轉入」唔喺度——佢只對已知消費商戶先算強轉賬字眼，
    /// 對未知商戶係收入字眼，呼叫方要另外處理。
    static func hasStrongTransferWording(_ text: String) -> Bool {
        let lower = normalizingSimplifiedChinese(text).lowercased()
        // Round66：沖正／拒付入賬／作廢／凍結解除係外部
        // 收支或者冇郁錢，唔係自己戶口轉賬，就算順帶寫
        // 「轉賬成功」都唔算強轉賬字眼。
        if containsAny(lower, lifecycleIncomeKeywords)
            || isTransactionLifecycleNotice(lower)
            || isChargebackRedebit(lower) {
            return false
        }
        let isTopUpToAccount = lower.contains("增值") && containsAny(lower, topUpAccountKeywords)
        // Round23：按揭還款／供樓自動轉賬唔係自己戶口之間轉賬，
        // 「還款／轉賬成功」喺呢度唔算強轉賬字眼（信用卡還款照舊）。
        if isMortgageRepaymentWording(lower) {
            return isTopUpToAccount
                || isOctopusTopUp(merchant: "", message: text)
        }
        // Round24：買入／賣出投資本金係自己戶口之間搬移，
        // 係強轉賬字眼，唔好俾「已扣賬／已入賬」判做支出／收入。
        if investmentTransferPair(in: lower) != nil {
            return true
        }
        // Round60：錢包增值充值提現／轉帳俾朋友係強轉賬
        // 字眼；消費券派發回贈入錢包係外部收入，唔算。
        if let eWallet = eWalletKind(in: lower) {
            switch eWallet {
            case .topUp, .withdraw, .friendTransfer:
                return true
            case .voucherIncome, .walletIncome, .fee:
                return false
            }
        }
        // Round62：便利店代繳／買點數卡／藥房配藥
        // 「轉賬成功」係俾外人嘅錢，唔係自己戶口轉賬；
        // 便利店增值八達通照舊係強轉賬（上面已判）。
        if conveniencePharmacyCategory(
            merchantLower: lower, in: lower) != nil,
           !isOctopusTopUp(merchant: "", message: text) {
            return false
        }
        // Round63：洗衣／寄件／家居維修「轉賬成功」
        // 係俾外人嘅錢，唔係自己戶口轉賬。
        if lifeServiceCategory(
            merchantLower: lower, in: lower) != nil {
            return false
        }
        // Round64：修鞋改衫／維修／曬相「轉賬成功」
        // 係俾外人嘅錢，唔係自己戶口轉賬。
        if dailyRepairCategory(
            merchantLower: lower, in: lower) != nil {
            return false
        }
        // Round25：過大禮／人情／婚宴訂金「轉賬成功」係俾
        // 外人嘅錢，唔係自己戶口之間轉賬，唔算強轉賬字眼；
        // 信用卡還款／增值照舊係。
        if weddingKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round26：陪月／託嬰／產檢「轉賬成功」係俾外人嘅
        // 錢，唔係自己戶口之間轉賬，唔算強轉賬字眼；
        // 信用卡還款／增值照舊係。
        if babyKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round27：裝修訂金／尾款「轉賬成功」係俾外人嘅
        // 錢，唔係自己戶口之間轉賬，唔算強轉賬字眼；裝修
        // 貸款還款同按揭還款一樣唔算；信用卡還款／增值
        // 照舊係。
        if renovationKind(in: lower) != nil,
           isRenovationLoanRepaymentWording(lower)
            || !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round28：強積金提取／整合係自己戶口之間搬移，
        // 係強轉賬字眼；年金保費／供款／歡送宴「轉賬成功」
        // 係俾外人嘅錢，退休金入賬係收入，都唔算；信用卡
        // 還款／增值照舊係。
        if retirementTransferPair(in: lower) != nil {
            return true
        }
        if retirementKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round29：緊急基金存入／提取係自己戶口之間搬移，
        // 係強轉賬字眼；援助金入賬／利息／捐款「轉賬成功」
        // 係外部收支，都唔算；信用卡還款／增值照舊係。
        if emergencyFundTransferPair(in: lower) != nil {
            return true
        }
        if emergencyFundKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round30：還卡數／結餘轉戶係自己戶口之間搬移，
        // 係強轉賬字眼（「還卡數」冇「還款」兩個字，以前
        // 唔算）；貸款供款／財務費用「轉賬成功」係俾外人
        // 嘅錢，唔算。信用卡還款照舊係。
        if let debt = debtKind(in: lower) {
            return debt == .cardTransfer || debt == .balanceTransfer
                || isTopUpToAccount
                || isOctopusTopUp(merchant: "", message: text)
        }
        // Round31：捐款／月捐「轉賬成功」係俾外人嘅錢，
        // 唔算強轉賬字眼；信用卡還款／增值照舊係。
        if charityKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round32：副業收入／入貨「轉賬成功」係外部收支，
        // 唔算強轉賬字眼；信用卡還款／增值照舊係。
        if sideHustleKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round35：院舍月費／暫託費「轉賬成功」係俾外人
        // 嘅錢，院舍按金退回係外部收入，都唔算強轉賬
        // 字眼；信用卡還款／增值照舊係。
        if elderlyCareKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round36：外傭月薪「轉賬成功」係俾外人嘅錢，
        // 中介費退款係外部收入，都唔算強轉賬字眼；信用
        // 卡還款／增值照舊係。
        if domesticHelperKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round37：學校雜費／學校債券「轉賬成功」係俾
        // 外人嘅錢，學校債券退款／學生津貼係外部收入，
        // 都唔算強轉賬字眼；信用卡還款／學生八達通增值
        // 照舊係。
        if schoolKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round38：殯儀費／帛金「轉賬成功」係俾外人嘅
        // 錢，收到帛金／殮葬費津貼係外部收入，都唔算強
        // 轉賬字眼；信用卡還款／增值照舊係。
        if funeralKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round39：律師費／訴訟費「轉賬成功」係俾外人嘅
        // 錢，賠償金／和解金係外部收入，都唔算強轉賬字
        // 眼；信用卡還款／增值照舊係。
        if legalKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round40：保費／續保「轉賬成功」係俾保險公司
        // 嘅錢，保險賠償／理賠係外部收入，都唔算強轉賬
        // 字眼；信用卡還款／增值照舊係。
        if insuranceKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round41：健身月費／場地租用「轉賬成功」係俾健
        // 身中心／康文署嘅錢，會籍退款係外部收入，都唔算
        // 強轉賬字眼；信用卡還款／增值照舊係。
        if fitnessKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round42：工作坊費／營地費「轉賬成功」係俾工
        // 作坊／營地嘅錢，工作坊退款係外部收入，都唔算
        // 強轉賬字眼；信用卡還款／增值照舊係。
        if hobbyKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round43：餐費／訂枱訂金「轉賬成功」係俾餐廳
        // 嘅錢，餐飲退款係外部收入，都唔算強轉賬字眼；
        // 信用卡還款／八達通增值照舊係。
        if diningKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round44：買餸錢／菜檔錢「轉賬成功」係俾超市
        // 街市嘅錢，超市退款係外部收入，都唔算強轉賬字
        // 眼；信用卡還款／八達通增值照舊係。
        if groceryKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round45：車費／月票「轉賬成功」係俾港鐵巴士的
        // 士嘅錢，車費退款係外部收入，都唔算強轉賬字
        // 眼；信用卡還款／八達通增值照舊係。
        if transportKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round46：電費／寬頻「轉賬成功」係俾水電煤寬
        // 頻電訊公司嘅錢，電費退款係外部收入，都唔算
        // 強轉賬字眼；信用卡還款／八達通增值照舊係。
        if utilitiesKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round47：網購／買衫「轉賬成功」係俾商戶嘅
        // 錢，購物退款係外部收入，都唔算強轉賬字眼；
        // 信用卡還款／八達通增值照舊係。
        if shoppingKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round48：戲飛／演唱會門票「轉賬成功」係
        // 俾場館平台嘅錢，戲院退款係外部收入，都唔
        // 算強轉賬字眼；信用卡還款／投注戶口增值照
        // 舊係。
        if entertainmentKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round49：剪髮／facial「轉賬成功」係俾美
        // 容院髮廊嘅錢，美容退款係外部收入，都唔算
        // 強轉賬字眼；信用卡還款／八達通增值照舊
        // 係。
        if beautyKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round50：睇醫生／診金「轉賬成功」係俾診
        // 所醫院嘅錢，醫療退款係外部收入，都唔算強
        // 轉賬字眼；信用卡還款／八達通增值照舊係。
        if medicalKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round51：寵物開支／貓糧「轉賬成功」係俾
        // 寵物店獸醫嘅錢，寵物退款係外部收入，都唔
        // 算強轉賬字眼；信用卡還款／八達通增值照舊
        // 係。
        if petKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round52：利是／聚會／夾錢「轉賬成功」係
        // 俾親友場地嘅錢，收利是／聚會退款係外部收
        // 入，都唔算強轉賬字眼；信用卡還款／八達通
        // 增值照舊係。
        if socialKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round53：教育開支／網課／培訓費「轉賬成
        // 功」係俾培訓機構學習平台嘅錢，課程退款係
        // 外部收入，都唔算強轉賬字眼；信用卡還款／
        // 八達通增值照舊係。
        if educationKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round54：旅行開支／機票／酒店「轉賬成
        // 功」係俾航空公司酒店旅行社嘅錢，機票酒店
        // 退款係外部收入，都唔算強轉賬字眼；信用卡
        // 還款／八達通增值照舊係。
        if travelKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round55：訂閱費／Netflix「轉賬成功」係俾
        // 平台嘅錢，訂閱退款係外部收入，都唔算強轉
        // 賬字眼；信用卡還款／八達通增值照舊係。
        if subscriptionKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round56：租金／交租「轉賬成功」係俾業主嘅
        // 錢，租金退款／收租係外部收入，都唔算強轉賬
        // 字眼；信用卡還款／八達通增值照舊係。
        if rentKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round57：出糧花紅「轉賬成功」係僱主俾自己
        // 嘅錢，人工成本係俾員工嘅錢，都唔算強轉賬字
        // 眼；信用卡還款／八達通增值照舊係。
        if salaryKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round58：信用卡還款找數／預借現金係強轉賬
        // 字眼；簽帳年費回贈「轉賬成功」係外部收支，
        // 唔算；八達通增值照舊係。
        if let creditCard = creditCardKind(in: lower) {
            if creditCard == .repayment || creditCard == .cashAdvance {
                return true
            }
            if !containsAny(lower, ["還款", "增值", "repayment"]) {
                return false
            }
        }
        // Round59：FPS轉數快轉帳係強轉賬字眼；銀行收
        // 費利息入票回贈「轉賬成功」係外部收支，唔算。
        if let bankFees = bankFeesKind(in: lower) {
            if bankFees == .fpsTransfer {
                return true
            }
            if !containsAny(lower, ["還款", "增值", "repayment"]) {
                return false
            }
        }
        // Round33：搬屋費／按金「轉賬成功」係俾外人嘅錢，
        // 按金退回係外部收入，都唔算強轉賬字眼；信用卡
        // 還款／增值照舊係。
        if movingKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        // Round34：簽證費／移民顧問「轉賬成功」係俾外人
        // 嘅錢，退款係外部收入，都唔算強轉賬字眼；信用卡
        // 還款／增值照舊係。
        if immigrationKind(in: lower) != nil,
           !containsAny(lower, ["還款", "增值", "repayment"]) {
            return false
        }
        return containsAny(lower, strongTransferKeywords)
            || isTopUpToAccount
            || isOctopusTopUp(merchant: "", message: text)
    }

    /// Round23：按揭還款用詞（供樓／按揭供款／按揭還款…）。
    /// 信用卡還款唔中呢度，照舊銀行→信用卡轉賬。
    private static func isMortgageRepaymentWording(_ lower: String) -> Bool {
        containsAny(lower, ["按揭還款", "按揭供款", "供樓", "樓按還款",
                            "樓按供款", "房屋貸款還款", "住屋貸款還款",
                            "mortgage repayment", "mortgage payment",
                            "home loan repayment"])
            && !containsAny(lower, ["信用卡", "credit card"])
    }

    /// Round10：已知轉賬嘅來源／目的地推斷。以前除八達通增值外
    /// destination 一律空、來源靠 inferAccountName 猜「邊個名出現過」：
    /// 「信用卡還款」來源變信用卡、目的地空，確認咗戶口結餘完全唔郁，
    /// 信用卡欠款永遠唔減、銀行又冇扣。還款固定 銀行 → 信用卡；
    /// 銀包增值（PayMe／WeChat Pay／AlipayHK）入返嗰個銀包；
    /// 八達通增值來源睇訊息證據（銀行戶口自動增值唔好當信用卡扣，
    /// 現金增值唔好當信用卡），冇證據先預設信用卡（Mox／Wallet 點卡）。
    /// 回 nil = 唔係已知轉賬，呼叫方用返原本推斷。
    static func transferAccounts(
        merchant: String, message: String
    ) -> (source: String, destination: String)? {
        let merchant = normalizingSimplifiedChinese(merchant)
        let message = normalizingSimplifiedChinese(message)
        let lower = (merchant + " " + message).lowercased()
        // Round66：沖正／拒付入賬／部分退款係外部收入、
        // 作廢／凍結解除冇郁錢，唔填轉賬雙邊（八達通增值
        // 沖正都係錢返信用卡，唔係再增值一次）。
        if containsAny(lower, lifecycleIncomeKeywords)
            || isTransactionLifecycleNotice(lower)
            || isChargebackRedebit(lower) {
            return nil
        }
        if isOctopusTopUp(merchant: merchant, message: message) {
            let source: String
            // Round62：便利店增值八達通通常現金增值，
            // 冇信用卡／銀行證據唔好當信用卡扣。
            if (lower.contains("現金") || lower.contains("cash")
                || containsAny(lower, convenienceMerchantKeywords))
                && !containsAny(lower, ["信用卡", "credit card",
                                        "mox", "wallet", "銀包",
                                        "apple pay", "銀行",
                                        "自動增值", "auto-reload",
                                        "auto reload"]) {
                source = "現金"
            } else if (lower.contains("銀行") || lower.contains("bank")
                        || lower.contains("戶口") || lower.contains("帳戶")
                        || lower.contains("賬戶") || lower.contains("自動增值")
                        || lower.contains("auto-reload") || lower.contains("auto reload"))
                        && !lower.contains("信用卡") && !lower.contains("credit card")
                        && !lower.contains("mox") && !lower.contains("wallet")
                        && !lower.contains("銀包") && !lower.contains("apple pay") {
                source = "銀行"
            } else {
                source = "信用卡"
            }
            return (source, "八達通")
        }
        // Round62：便利店代繳／點數卡／藥房配藥／藥妝
        // 係外部收支，唔填轉賬目的地。
        if conveniencePharmacyCategory(
            merchantLower: merchant.lowercased(), in: lower) != nil {
            return nil
        }
        // Round63：洗衣／寄件／家居維修係外部收支，
        // 唔填轉賬目的地。
        if lifeServiceCategory(
            merchantLower: merchant.lowercased(), in: lower) != nil {
            return nil
        }
        // Round64：街坊維修小服務係外部收支，唔填
        // 轉賬目的地。
        if dailyRepairCategory(
            merchantLower: merchant.lowercased(), in: lower) != nil {
            return nil
        }
        // Round23：按揭還款唔係入信用卡戶口，唔填轉賬目的地。
        if isMortgageRepaymentWording(lower) {
            return nil
        }
        // Round24：投資買賣本金填銀行 ↔ 證券戶口／定期存款，
        // 結餘雙邊入賬，唔好當外部支出／收入。
        if let pair = investmentTransferPair(in: lower) {
            return pair
        }
        // Round60：錢包增值填銀行／信用卡→錢包、提現填
        // 錢包→銀行、轉帳俾朋友填錢包→空；消費券回贈係
        // 外部收入唔填目的地。
        if let eWallet = eWalletKind(
            in: lower, merchantLower: merchant.lowercased()) {
            let wallet = eWalletAccountName(in: lower)
            switch eWallet {
            case .topUp:
                let source = containsAny(
                    lower, ["信用卡", "credit card", "mox"])
                    ? "信用卡" : "銀行"
                return (source, wallet)
            case .withdraw:
                return (wallet, "銀行")
            case .friendTransfer:
                return (wallet, "")
            case .voucherIncome, .walletIncome, .fee:
                return nil
            }
        }
        // Round25：婚禮開支／禮金係外部收支，唔填轉賬目的地；
        // 信用卡還款／銀包增值照舊填（下面判斷）。
        if weddingKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round26：育兒開支／生育津貼係外部收支，唔填轉賬
        // 目的地；信用卡還款／銀包增值照舊填（下面判斷）。
        if babyKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round27：裝修開支／津貼係外部收支，唔填轉賬
        // 目的地；裝修貸款還款唔係入信用卡戶口，一樣唔填；
        // 信用卡還款／銀包增值照舊填（下面判斷）。
        if renovationKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           isRenovationLoanRepaymentWording(lower)
            || !containsAny(lower, ["還款", "repayment", "增值",
                                   "top-up", "top up", "充值"]) {
            return nil
        }
        // Round28：強積金提取填強積金戶口 → 銀行、整合填
        // 強積金戶口 → 強積金戶口，結餘雙邊入賬；退休金／
        // 年金保費等外部收支唔填轉賬目的地，信用卡還款／
        // 銀包增值照舊填（下面判斷）。
        if let pair = retirementTransferPair(in: lower) {
            return pair
        }
        if retirementKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round29：存入緊急基金填銀行 → 緊急基金、提取填
        // 緊急基金 → 銀行，結餘雙邊入賬；援助金／利息／
        // 捐款係外部收支唔填轉賬目的地，信用卡還款／銀包
        // 增值照舊填（下面判斷）。
        if let pair = emergencyFundTransferPair(in: lower) {
            return pair
        }
        if emergencyFundKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round30：還卡數／結餘轉戶填銀行 → 信用卡；
        // 貸款供款／財務費用／朋友還錢係外部收支，唔填
        // 轉賬目的地（以前私人貸款還款俾「還款」填咗入
        // 信用卡戶口，欠款無端端減）。
        if let debt = debtKind(in: lower, merchantLower: merchant.lowercased()) {
            switch debt {
            case .cardTransfer, .balanceTransfer:
                return ("銀行", "信用卡")
            case .loanExpense, .feeExpense, .income:
                if !containsAny(lower, ["增值", "top-up", "top up", "充值"]) {
                    return nil
                }
            }
        }
        // Round31：慈善捐款／收到捐款係外部收支，唔填
        // 轉賬目的地；信用卡還款／銀包增值照舊填。
        if charityKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round32：副業收入／入貨檔租係外部收支，唔填
        // 轉賬目的地；信用卡還款／銀包增值照舊填。
        if sideHustleKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round35：護老開支／院舍按金退回係外部收支，唔
        // 填轉賬目的地；信用卡還款／銀包增值照舊填。
        if elderlyCareKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round36：外傭開支／中介費退款係外部收支，唔填
        // 轉賬目的地；信用卡還款／銀包增值照舊填。
        if domesticHelperKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round37：學校開支／學校債券退款／學生津貼係
        // 外部收支，唔填轉賬目的地；信用卡還款／學生
        // 八達通增值照舊填。
        if schoolKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round38：喪禮開支／收到帛金／殮葬費津貼係
        // 外部收支，唔填轉賬目的地；信用卡還款／增值
        // 照舊填。
        if funeralKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round39：法律開支／賠償金和解金係外部收支，唔
        // 填轉賬目的地；信用卡還款／增值照舊填。
        if legalKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round40：保費／保險賠償係外部收支，唔填轉賬
        // 目的地；信用卡還款／增值照舊填。
        if insuranceKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round41：健身月費／會籍退款係外部收支，唔填轉
        // 賬目的地；信用卡還款／增值照舊填。
        if fitnessKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round42：工作坊費／工作坊退款係外部收支，唔
        // 填轉賬目的地；信用卡還款／增值照舊填。
        if hobbyKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round43：餐費／餐飲退款係外部收支，唔填轉賬
        // 目的地；信用卡還款／增值照舊填。
        if diningKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round44：買餸錢／超市退款係外部收支，唔填轉
        // 賬目的地；信用卡還款／增值照舊填。
        if groceryKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round45：車費／月票退款係外部收支，唔填轉賬目
        // 的地；信用卡還款／八達通增值照舊填。
        if transportKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round46：電費／寬頻退款係外部收支，唔填轉賬
        // 目的地；信用卡還款／八達通增值照舊填。
        if utilitiesKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round47：購物開支／購物退款係外部收支，唔填
        // 轉賬目的地；信用卡還款／八達通增值照舊填。
        if shoppingKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round48：娛樂開支／戲院退款係外部收支，
        // 唔填轉賬目的地；信用卡還款／投注戶口增值
        // 照舊填。
        if entertainmentKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round49：美容開支／美容退款係外部收支，
        // 唔填轉賬目的地；信用卡還款／八達通增值照
        // 舊填。
        if beautyKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round50：醫療開支／醫療退款係外部收支，
        // 唔填轉賬目的地；信用卡還款／八達通增值照
        // 舊填。
        if medicalKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round51：寵物開支／寵物退款係外部收支，
        // 唔填轉賬目的地；信用卡還款／八達通增值照
        // 舊填。
        if petKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round52：利是／聚會／收利是係外部收支，
        // 唔填轉賬目的地；信用卡還款／八達通增值照
        // 舊填。
        if socialKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round53：教育開支／課程退款係外部收支，唔
        // 填轉賬目的地；信用卡還款／八達通增值照舊
        // 填。
        if educationKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round54：旅行開支／機票酒店退款係外部收
        // 支，唔填轉賬目的地；信用卡還款／八達通增
        // 值照舊填。
        if travelKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round55：訂閱開支／訂閱退款係外部收支，唔
        // 填轉賬目的地；信用卡還款／八達通增值照舊
        // 填。
        if subscriptionKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round56：租金開支／租金退款係外部收支，唔
        // 填轉賬目的地；信用卡還款／八達通增值照舊
        // 填。
        if rentKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round58：信用卡還款找數填銀行→信用卡、預
        // 借現金填信用卡→銀行（櫃員機攞現金填現金）；
        // 簽帳年費回贈積分係外部收支，唔填轉賬目的
        // 地；八達通增值上面已先處理。
        if let creditCard = creditCardKind(
            in: lower, merchantLower: merchant.lowercased()) {
            switch creditCard {
            case .repayment:
                return ("銀行", "信用卡")
            case .cashAdvance:
                let destination = containsAny(lower, ["atm", "櫃員機"])
                    ? "現金" : "銀行"
                return ("信用卡", destination)
            case .spending, .fee, .income, .installment, .pointsTransfer:
                if !containsAny(lower, ["還款", "repayment", "增值",
                                        "top-up", "top up", "充值"]) {
                    return nil
                }
            }
        }
        // Round59：FPS轉帳填來源銀行、目的地留空俾
        // 用戶核對收款人（錢去咗外人戶口，唔好填銀行
        // →銀行扮自己搬錢）；收費入票利息回贈係外部
        // 收支，唔填轉賬目的地。
        if let bankFees = bankFeesKind(
            in: lower, merchantLower: merchant.lowercased()) {
            switch bankFees {
            case .fpsTransfer:
                return ("銀行", "")
            case .fee, .chequeDeposit, .interestIncome, .bankIncome:
                if !containsAny(lower, ["還款", "repayment", "增值",
                                        "top-up", "top up", "充值"]) {
                    return nil
                }
            }
        }
        // Round57：薪金收入／人工成本支出係外部收
        // 支，唔填轉賬目的地；信用卡還款／八達通增值
        // 照舊填。
        if salaryKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round33：搬屋開支／按金退回係外部收支，唔填
        // 轉賬目的地；信用卡還款／銀包增值照舊填。
        if movingKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        // Round34：移民開支／簽證費退款係外部收支，唔填
        // 轉賬目的地；信用卡還款／銀包增值照舊填。
        if immigrationKind(in: lower, merchantLower: merchant.lowercased()) != nil,
           !containsAny(lower, ["還款", "repayment", "增值",
                                "top-up", "top up", "充值"]) {
            return nil
        }
        if lower.contains("還款") || lower.contains("repayment") {
            // 還款入信用卡戶口；來源預設銀行（用戶可喺待確認改）。
            return ("銀行", "信用卡")
        }
        let isTopUp = lower.contains("增值") || lower.contains("top-up")
            || lower.contains("top up") || lower.contains("充值")
        if isTopUp {
            let destination: String?
            if containsPayMeWord(lower) {
                destination = "PayMe"
            } else if lower.contains("wechat") || lower.contains("微信") {
                destination = "WeChat Pay"
            } else if lower.contains("alipay") || lower.contains("支付寶") {
                destination = "AlipayHK"
            } else if lower.contains("tap&go") || lower.contains("tap & go")
                        || lower.contains("tap and go")
                        || lower.contains("拍住賞") {
                // Round66：增值去 Tap&Go／BoC Pay／PayPal／
                // 八達通銀包入返嗰個錢包戶口。
                destination = "Tap&Go"
            } else if lower.contains("boc pay") || lower.contains("bocpay") {
                destination = "BoC Pay"
            } else if lower.contains("paypal") || lower.contains("貝寶") {
                destination = "PayPal"
            } else if lower.contains("八達通銀包")
                        || lower.contains("octopus wallet")
                        || lower.contains("八達通錢包") {
                destination = "八達通"
            } else {
                destination = nil
            }
            if let destination = destination {
                let source = (lower.contains("信用卡") || lower.contains("credit card")
                    || lower.contains("mox")) ? "信用卡" : "銀行"
                return (source, destination)
            }
        }
        return nil
    }

    /// 係咪八達通增值（信用卡／Mox → 八達通嘅轉賬，唔係消費）：
    /// (a) 商戶描述係 OCL*OCTOPUS（八達通卡公司收費描述，容許
    ///     空格／符號變化，例如「OCL * OCTOPUS」）；
    /// (b) 增值／top-up／auto-reload 字眼 + 八達通／Octopus；
    /// (c) 商戶本身係 Octopus／八達通，而資金來源係 Mox／信用卡
    ///     （銀行卡扣 Octopus 商戶只會係增值，車費係扣八達通餘額）；
    /// (d) 商戶係 Octopus／八達通 + Wallet／Apple Pay 證據，而且
    ///     冇消費／付款字眼（錢包增值通知通常冇方向詞）。
    /// 用八達通俾錢（例如「八達通扣賬」「以八達通於麥當勞付款」）
    /// 商戶唔係八達通本身或者冇資金來源證據，唔會中呢度，照舊支出。
    static func isOctopusTopUp(merchant: String, message: String) -> Bool {
        // Round65：八达通增值等簡體寫法先正規化做八達通增值。
        let merchant = normalizingSimplifiedChinese(merchant)
        let merchantLower = merchant.lowercased()
        let lower = normalizingSimplifiedChinese(message).lowercased()
        let combined = merchantLower + " " + lower
        // Round61 sweep：八達通增值回贈／交通津貼增
        // 值／增值手續費唔係增值本金轉賬，各跟收入
        // 其他／薪金／費用支出。
        if containsAny(combined, ["回贈", "津貼", "補貼",
                                  "手續費", "服務費"]) {
            return false
        }
        let compact = String(combined.filter { $0.isLetter || $0.isNumber })
        if compact.contains("ocloctopus") {
            return true
        }
        // Round19：樂悠咭係長者八達通，增值同八達通增值一樣係
        // 轉賬唔係消費（用樂悠咭俾車費／買嘢冇增值字眼唔中）。
        let mentionsOctopus = combined.contains("octopus") || combined.contains("八達通")
            || combined.contains("樂悠咭") || combined.contains("joyyou")
        guard mentionsOctopus else { return false }
        let topUpWording = ["增值", "top-up", "top up", "topup", "auto-reload", "auto reload"]
        if containsAny(combined, topUpWording) {
            return true
        }
        let merchantIsOctopus = merchantLower.contains("octopus") || merchant.contains("八達通")
            || merchant.contains("樂悠咭") || merchantLower.contains("joyyou")
        guard merchantIsOctopus else { return false }
        if lower.contains("mox") || lower.contains("信用卡") {
            return true
        }
        let walletEvidence = ["wallet", "apple pay", "銀包", "錢包"]
        // Round66：八達通銀包轉帳俾朋友／收款係錢包轉賬，
        // 唔係增值，唔好俾 Wallet 證據判做增值轉賬。
        let expenseWording = ["消費", "付款", "簽賬", "扣賬", "扣款",
                              "轉帳俾", "轉賬俾", "轉帳給", "轉賬給",
                              "收款"]
        return containsAny(lower, walletEvidence) && !containsAny(lower, expenseWording)
    }

    /// 由卡或票證字串抽尾四位數字（例如 "八達通 •••• 1234"）。
    static func cardLast4(fromCardText cardText: String) -> String? {
        // Round53 fuzz3：全形數字先摺半形——以前 filter isNumber
        // 照收「１２３４」原樣存，merge 同卡證據同半形「1234」
        // exact 對唔上，未知＋未知同一張卡都合併唔到變重複。
        let folded = normalizingFullWidth(cardText)
        if let extracted = extractCardLast4(from: folded) {
            return extracted
        }
        let digits = folded.filter { $0.isNumber && $0.isASCII }
        guard digits.count >= 4 else { return nil }
        return String(digits.suffix(4))
    }

    // MARK: - 金額抽取

    private struct AmountCandidate {
        var amountMinor: Int
        var currencyCode: String
        var currencyAmbiguous: Bool
        var range: NSRange
        var score: Int
        /// Parser round9：CR／DR 後綴、括號退款俾嘅
        /// 方向提示（nil = 冇）。只喺方向唔係肯定轉賬
        /// 嗰陣先覆寫，唔搶還款／增值轉賬。
        var directionHint: TransactionDirection? = nil
        /// Parser round9：金額冇貨幣標記（金額：／
        /// Amount: 標籤、裸 CR／DR、裸括號退款），
        /// 假設港幣，要待確認。
        var assumedCurrency: Bool = false
    }

    private static func amountCandidates(in message: String) -> [AmountCandidate] {
        let nsMessage = message as NSString
        var candidates: [AmountCandidate] = []

        // 格式 A：貨幣在前，例如 HKD 342.50 / HK$12.5 / $88 / ¥1,200 / 港幣 123.45。
        // 容許負號喺貨幣同金額之間（退款通知常見「HKD -59.00」／「HK$-59.00」，
        // 金額照取絕對值，方向由退款等字眼決定）；全形＄亦當港幣。
        // 貨幣同金額之間容許一兩個符號／emoji（「HKD💰68.00」「HKD: 68」），
        // 但符號唔可以係小數點／逗號：Overnight Part A A1，
        // 「HKD .50」以前小數點俾符號位食咗，剩「50」變
        // HK$50（100 倍）。子單位金額「.50」要成個認做
        // 0.50（格式 A／B／C／D／E／F 一致）。
        // 金額尾隨畸形逗號（1,23）／三位小數（100.123）唔好截斷誤讀，拒絕成個候選。
        let patternA = #"(HKD|HK\$|＄|港幣|港元|USD|US\$|JPY|KRW|THB|CNY|RMB|人民幣|韓元|韓圜|泰銖|泰幣|EUR|GBP|£|€|¥|￥|円|₩|원|฿|บาท|TWD|NT\$|新台幣|台幣|SGD|S\$|新加坡元|坡幣|AUD|A\$|澳門幣|澳門元|MOP|澳元|澳幣|CAD|C\$|加元|加幣|NZD|NZ\$|紐元|紐幣|CHF|瑞士法郎|MYR|馬幣|(?<![A-Za-z])RM|PHP|₱|披索|IDR|印尼盾|(?<![A-Za-z])Rp|VND|₫|越南盾|INR|₹|盧比|AED|迪拉姆|(?<![A-Za-z])SEK(?![A-Za-z])|(?<![A-Za-z])NOK(?![A-Za-z])|(?<![A-Za-z])DKK(?![A-Za-z])|(?<![A-Za-z])PLN(?![A-Za-z])|(?<![A-Za-z])CZK(?![A-Za-z])|(?<![A-Za-z])HUF(?![A-Za-z])|(?<![A-Za-z])TRY(?![A-Za-z])|(?<![A-Za-z])ZAR(?![A-Za-z])|(?<![A-Za-z])MXN(?![A-Za-z])|(?<![A-Za-z])BRL(?![A-Za-z])|(?<![A-Za-z])SAR(?![A-Za-z])|(?<![A-Za-z])QAR(?![A-Za-z])|(?<![A-Za-z])LKR(?![A-Za-z])|(?<![A-Za-z])PKR(?![A-Za-z])|(?<![A-Za-z])BDT(?![A-Za-z])|(?<![A-Za-z])MMK(?![A-Za-z])|(?<![A-Za-z])KHR(?![A-Za-z])|(?<![A-Za-z])BND(?![A-Za-z])|(?<![A-Za-z])KWD(?![A-Za-z])|(?<![A-Za-z])BHD(?![A-Za-z])|(?<![A-Za-z])OMR(?![A-Za-z])|\$)\s*(?:[^\p{L}\p{N}\s.,]{1,2}\s*)?[-−]?\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?|\.[0-9]{1,2})(?![0-9])(?!,[0-9])(?!\.[0-9])"#
        // 格式 B：金額在前，例如 342.50港元 / 1,200日圓 / 88元 / 123.45 港元
        // 前面唔可以係數字／逗號，避免畸形「1,23港元」由 23 開始誤讀。
        let patternB = #"(?<![0-9,.])([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?|\.[0-9]{1,2})(?![0-9])(?!,[0-9])(?!\.[0-9])\s*(?:[^\p{L}\p{N}\s.,]{1,2}\s*)?(港元|港幣|人民幣|日圓|日元|円|韓元|韓圜|원|泰銖|泰幣|บาท|美元|歐元|英鎊|新台幣|台幣|新加坡元|坡幣|澳門幣|澳門元|澳元|澳幣|加元|加幣|紐元|紐幣|瑞士法郎|馬幣|披索|印尼盾|越南盾|盧比|迪拉姆|HKD|USD|JPY|KRW|THB|CNY|RMB|EUR|GBP|TWD|SGD|AUD|CAD|MOP|NZD|CHF|MYR|PHP|IDR|VND|INR|AED|(?<![A-Za-z])SEK(?![A-Za-z])|(?<![A-Za-z])NOK(?![A-Za-z])|(?<![A-Za-z])DKK(?![A-Za-z])|(?<![A-Za-z])PLN(?![A-Za-z])|(?<![A-Za-z])CZK(?![A-Za-z])|(?<![A-Za-z])HUF(?![A-Za-z])|(?<![A-Za-z])TRY(?![A-Za-z])|(?<![A-Za-z])ZAR(?![A-Za-z])|(?<![A-Za-z])MXN(?![A-Za-z])|(?<![A-Za-z])BRL(?![A-Za-z])|(?<![A-Za-z])SAR(?![A-Za-z])|(?<![A-Za-z])QAR(?![A-Za-z])|(?<![A-Za-z])LKR(?![A-Za-z])|(?<![A-Za-z])PKR(?![A-Za-z])|(?<![A-Za-z])BDT(?![A-Za-z])|(?<![A-Za-z])MMK(?![A-Za-z])|(?<![A-Za-z])KHR(?![A-Za-z])|(?<![A-Za-z])BND(?![A-Za-z])|(?<![A-Za-z])KWD(?![A-Za-z])|(?<![A-Za-z])BHD(?![A-Za-z])|(?<![A-Za-z])OMR(?![A-Za-z])|HK\$|US\$|NT\$|(?<![A-Za-z])RM(?![A-Za-z])|(?<![A-Za-z])Rp(?![A-Za-z])|蚊(?!子)|元)"#

        // Parser round9 格式 C：3 位小數貨幣 KWD／BHD／
        // OMR（「KWD 12.345」／「12.345 OMR」）。格式
        // A／B 只容許 2 位小數，呢啲金額以前成條搵唔
        // 到；港幣 3 位小數照舊拒絕，唔喺度放寬。
        let patternC = #"(?<![A-Za-z])(KWD|BHD|OMR)(?![A-Za-z])\s*(?:[^\p{L}\p{N}\s.,]{1,2}\s*)?[-−]?\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,3})?|[0-9]+(?:\.[0-9]{1,3})?|\.[0-9]{1,3})(?![0-9])(?!,[0-9])(?!\.[0-9])"#
        let patternC2 = #"(?<![0-9,.])([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,3})?|[0-9]+(?:\.[0-9]{1,3})?|\.[0-9]{1,3})(?![0-9])(?!,[0-9])(?!\.[0-9])\s*(?<![A-Za-z])(KWD|BHD|OMR)(?![A-Za-z])"#
        // Parser round9 格式 D：標籤金額冇貨幣標記，
        // 只認「金額：」／「Amount:」（交易金額：都算，
        // 應繳／尚欠／最低還款金額同 Total／Balance／
        // Outstanding Amount 唔算，嗰啲係應繳／結餘
        // 通知）。假設港幣＋待確認；後面跟住貨幣
        // 代碼嗰陣由格式 A／B 處理，唔重複入候選。
        let patternD = #"(?:(?<!應繳)(?<!尚欠)(?<!最低還款)(?<!結餘)金額|(?<!total )(?<!balance )(?<!outstanding )(?<!due )(?<![A-Za-z])amount)\s*[:：]\s*[-−]?\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?|\.[0-9]{1,2})(?![0-9])(?!,[0-9])(?!\.[0-9])(?!\s*%)(?![/-][0-9])(?!\s*(?:HKD|USD|JPY|KRW|THB|CNY|RMB|EUR|GBP|TWD|SGD|AUD|CAD|MOP|NZD|CHF|MYR|PHP|IDR|VND|INR|AED|SEK|NOK|DKK|PLN|CZK|HUF|TRY|ZAR|MXN|BRL|SAR|QAR|LKR|PKR|BDT|MMK|KHR|BND|KWD|BHD|OMR|港元|港幣|元)(?![A-Za-z]))"#
        // Parser round9 格式 E：裸金額＋CR／DR 後綴
        // （結單寫法「25,000.00 CR」／「128.00 DR」），
        // 假設港幣＋待確認，方向由後綴定。CR／DR 要
        // 係獨立字，CREDIT／DRIVE 唔中。
        let patternE = #"(?<![0-9,.])([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?|\.[0-9]{1,2})(?![0-9])(?!,[0-9])(?!\.[0-9])\s*(CR|DR)(?![A-Za-z])"#
        // Parser round9 格式 F：裸括號金額退款
        // （「退款成功（59.00）」／"refund (59.00)"），
        // 假設港幣＋待確認＋收入提示；冇退款字眼嘅
        // 括號金額喺下面過濾走，唔好將原價括號當退款。
        let patternF = #"[\(（]\s*[-−]?\s*([0-9]{1,3}(?:,[0-9]{3})*\.[0-9]{1,2}|[0-9]+\.[0-9]{1,2}|\.[0-9]{1,2})(?![0-9])(?!,[0-9])(?!\.[0-9])\s*[\)）]"#

        // Overnight round21 格式 G：越南盾／印尼盾本地寫法用
        // 點做千分位（「VND 1.500.000」河內酒店、「Rp 250.000」），
        // 格式 A 只容許逗號千分位＋1-2 位小數，呢啲金額以前
        // 成條搵唔到被忽略。只俾 VND／IDR（零小數、點千分位
        // 係官方格式）；JPY／KRW／港幣點係小數點，唔放寬，
        // 「JPY 12.800」唔可以讀做 12800。金額在前（G2）一樣。
        let patternG = #"(VND|IDR|₫|越南盾|印尼盾|(?<![A-Za-z])Rp)\s*(?:[^\p{L}\p{N}\s.,]{1,2}\s*)?[-−]?\s*([0-9]{1,3}(?:\.[0-9]{3})+)(?![0-9])(?!,[0-9])(?!\.[0-9])"#
        let patternG2 = #"(?<![0-9,.])([0-9]{1,3}(?:\.[0-9]{3})+)(?![0-9])(?!,[0-9])(?!\.[0-9])\s*(VND|IDR|₫|越南盾|印尼盾|(?<![A-Za-z])Rp(?![A-Za-z]))"#
        collect(pattern: patternG, currencyGroup: 1, amountGroup: 2, in: nsMessage, into: &candidates)
        collect(pattern: patternG2, currencyGroup: 2, amountGroup: 1, in: nsMessage, into: &candidates)
        collect(pattern: patternC, currencyGroup: 1, amountGroup: 2, in: nsMessage, into: &candidates)
        collect(pattern: patternC2, currencyGroup: 2, amountGroup: 1, in: nsMessage, into: &candidates)
        collect(pattern: patternA, currencyGroup: 1, amountGroup: 2, in: nsMessage, into: &candidates)
        collect(pattern: patternB, currencyGroup: 2, amountGroup: 1, in: nsMessage, into: &candidates)
        collect(pattern: patternD, currencyGroup: nil, amountGroup: 1,
                fixedCurrencyCode: "HKD", assumedCurrency: true,
                in: nsMessage, into: &candidates)
        collect(pattern: patternE, currencyGroup: nil, amountGroup: 1,
                directionGroup: 2,
                fixedCurrencyCode: "HKD", assumedCurrency: true,
                in: nsMessage, into: &candidates)
        let lowerMessage = message.lowercased()
        if containsAny(lowerMessage,
                       ["退款", "退回", "refund", "credited",
                        "已入賬", "已入帳"]) {
            collect(pattern: patternF, currencyGroup: nil,
                    amountGroup: 1, fixedDirectionHint: .income,
                    fixedCurrencyCode: "HKD",
                    assumedCurrency: true,
                    in: nsMessage, into: &candidates)
        }

        // 去重：範圍重疊嘅候選只留第一個（格式 A 優先）。
        var deduped: [AmountCandidate] = []
        for candidate in candidates where candidate.amountMinor > 0 {
            if deduped.contains(where: { NSIntersectionRange($0.range, candidate.range).length > 0 }) {
                continue
            }
            deduped.append(candidate)
        }
        return deduped
    }

    private static func collect(
        pattern: String,
        currencyGroup: Int?,
        amountGroup: Int,
        directionGroup: Int? = nil,
        fixedDirectionHint: TransactionDirection? = nil,
        fixedCurrencyCode: String? = nil,
        assumedCurrency: Bool = false,
        in nsMessage: NSString,
        into candidates: inout [AmountCandidate]
    ) {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
        let fullRange = NSRange(location: 0, length: nsMessage.length)
        for match in regex.matches(in: nsMessage as String, range: fullRange) {
            let neededGroups = [currencyGroup, amountGroup,
                                directionGroup].compactMap { $0 }
            guard match.numberOfRanges > (neededGroups.max() ?? 0)
            else { continue }
            let amountToken = nsMessage.substring(
                with: match.range(at: amountGroup))
            var currencyCode: String
            var ambiguous: Bool
            if let currencyGroup {
                let currencyToken = nsMessage.substring(
                    with: match.range(at: currencyGroup))
                (currencyCode, ambiguous) =
                    normalizeCurrency(currencyToken)
                // Overnight round4 A13：¥／￥ 本身有歧義，但
                // 訊息寫明人民幣／日圓結算就跟語境定，唔好
                // 一律當日圓再標待確認（深圳商戶 ¥910 人民幣
                // 結算以前入 JPY）。兩邊語境都有就保持歧義。
                if currencyToken == "¥" || currencyToken == "￥" {
                    let context = (nsMessage as String).lowercased()
                    // Overnight round65：內地平台（淘寶／閒魚／
                    // 小紅書／Bilibili／支付寶等）嘅 ¥ 係人民幣，
                    // 以前一律當日圓，金額仲縮咗 100 倍入帳。
                    let cnyContext = containsAny(context, [
                        "人民幣", "rmb", "cny", "內地", "内地",
                        "淘寶", "淘宝", "閒魚", "闲鱼", "小紅書",
                        "小红书", "bilibili", "嗶哩嗶哩", "哔哩哔哩",
                        "支付寶", "支付宝", "微信支付", "拼多多",
                        "京東", "京东", "天貓", "天猫", "抖音",
                        "快手", "賣家貨款", "卖家货款",
                        "携程", "攜程", "去哪儿", "去哪兒", "飞猪",
                        "飛豬", "腾讯", "騰訊", "网易", "網易",
                        "中国移动", "中國移動", "中国联通",
                        "中国电信", "税务局", "稅務局",
                        "个人所得税", "個人所得稅", "美团", "美團",
                        "饿了么", "餓了麼", "滴滴", "12306",
                        "中国", "中國", "深圳", "国家电网",
                        "國家電網", "平安保险", "平安保險",
                        "中国人寿", "中國人壽", "地铁", "地鐵"])
                    let jpyContext = containsAny(context, [
                        "日圓", "日元", "jpy", "日本", "東京",
                        "大阪", "京都"])
                    if cnyContext && !jpyContext {
                        currencyCode = "CNY"
                        ambiguous = false
                    }
                    if jpyContext && !cnyContext {
                        ambiguous = false
                    }
                }
            } else {
                currencyCode = fixedCurrencyCode ?? "HKD"
                ambiguous = false
            }
            // Overnight round4 A11：零小數貨幣（JPY／KRW／
            // VND／IDR）帶非零小數（JPY 12,800.50）以前靜靜
            // 四捨五入入帳；金額照入但標歧義待確認，唔好
            // 靜默改數，亦唔好成筆唔見。
            // Overnight round21：VND／IDR 點千分位（1.500.000）
            // 啲點唔係小數點，唔標歧義；真小數（VND 100.50）
            // 照舊標待確認。
            let isDotThousands = (currencyCode == "VND"
                    || currencyCode == "IDR")
                && amountToken.range(
                    of: "^[0-9]{1,3}(\\.[0-9]{3})+$",
                    options: .regularExpression) != nil
            if CurrencyMinorUnits.exponent(for: currencyCode) == 0,
               !isDotThousands,
               let dot = amountToken.firstIndex(of: "."),
               amountToken[amountToken.index(after: dot)...]
                   .contains(where: { $0 != "0" }) {
                ambiguous = true
            }
            guard let amountMinor = minorUnits(
                amountToken: amountToken,
                currencyCode: currencyCode) else { continue }
            var score = scoreCandidate(range: match.range,
                                       in: nsMessage)
            // Parser round9：CR／DR 後綴（格式 E 捕獲組，
            // 或者貼住有貨幣金額後面「HKD 500.00 CR」／
            // 「500.00 HKD DR」）定方向；結單金額有後綴
            // 本身係交易證據，輕微加分贏純結餘，但唔夠
            // 贏結餘關鍵字扣分（結餘 CR 唔會搶交易額）。
            var directionHint = fixedDirectionHint
            if let directionGroup {
                let suffix = nsMessage.substring(
                    with: match.range(at: directionGroup))
                    .uppercased()
                directionHint = suffix == "CR" ? .income : .expense
            } else if directionHint == nil {
                directionHint = crDrSuffixHint(
                    after: match.range, in: nsMessage)
            }
            if directionHint != nil { score += 30 }
            // Parser round9：括號包住有貨幣金額＋附近有
            // 退款字眼（「退款（HKD 59.00）」）係收入；
            // 冇退款字眼嘅括號（原價）唔俾提示。
            if directionHint == nil,
               isParenthesisedRefund(range: match.range,
                                     in: nsMessage) {
                directionHint = .income
            }
            candidates.append(AmountCandidate(
                amountMinor: amountMinor,
                currencyCode: currencyCode,
                currencyAmbiguous: ambiguous,
                range: match.range,
                score: score,
                directionHint: directionHint,
                assumedCurrency: assumedCurrency
            ))
        }
    }

    /// Parser round9：金額範圍之後緊貼 CR／DR 後綴
    /// （容許空格，CR／DR 後面唔可以再跟英文字母，
    /// CREDIT／DRIVE 唔算）。
    private static func crDrSuffixHint(
        after range: NSRange, in nsMessage: NSString
    ) -> TransactionDirection? {
        let start = range.location + range.length
        guard start < nsMessage.length else { return nil }
        let tail = nsMessage.substring(from: start)
        guard let regex = try? NSRegularExpression(
            pattern: "^\\s*(CR|DR)(?![A-Za-z])",
            options: [.caseInsensitive]),
            let match = regex.firstMatch(
                in: tail,
                range: NSRange(location: 0,
                               length: (tail as NSString).length))
        else { return nil }
        let suffix = (tail as NSString)
            .substring(with: match.range(at: 1)).uppercased()
        return suffix == "CR" ? .income : .expense
    }

    /// Parser round9：金額俾括號包住（「（HKD 59.00）」
    /// ／「HKD (59.00)」）而且括號附近 30 字內有退款
    /// 字眼，先當括號退款收入。
    private static func isParenthesisedRefund(
        range: NSRange, in nsMessage: NSString
    ) -> Bool {
        let beforeStart = max(0, range.location - 30)
        let before = nsMessage.substring(with: NSRange(
            location: beforeStart,
            length: range.location - beforeStart))
        let afterStart = range.location + range.length
        let afterLength = min(30, nsMessage.length - afterStart)
        let after = afterLength > 0
            ? nsMessage.substring(with: NSRange(
                location: afterStart, length: afterLength))
            : ""
        let opensBefore = before.hasSuffix("(")
            || before.hasSuffix("（")
            || before.lowercased().hasSuffix("( ")
        let closesAfter = after.hasPrefix(")")
            || after.hasPrefix("）")
        // 「HKD (59.00)」：貨幣喺括號外，金額範圍入面
        // 已經包埋「(」，範圍尾係金額、後面係「)」。
        let opensInside = nsMessage.substring(with: range)
            .contains("(")
            || nsMessage.substring(with: range).contains("（")
        guard (opensBefore || opensInside), closesAfter
        else { return false }
        let context = (before + after).lowercased()
        return containsAny(context,
                           ["退款", "退回", "refund", "credited"])
    }

    /// 計分：交易關鍵字附近加分，結餘關鍵字附近扣分。
    /// 同一邊（金額之前／之後）兩類字眼都出現嗰陣，離金額最近嗰類贏：
    /// 「結餘 HKD 12,345，於百佳簽賬 HKD 342」入面，交易金額之前嘅
    /// 「簽賬」貼過遠處嘅「結餘」，唔應該俾結餘字眼扣分；調轉
    /// 「簽賬 HKD 0，結餘 HKD 100」嘅結餘金額之前「結餘」貼過「簽賬」，
    /// 唔應該拎到交易加分變成入帳金額。
    private static func scoreCandidate(range: NSRange, in nsMessage: NSString) -> Int {
        let beforeStart = max(0, range.location - 40)
        let before = nsMessage.substring(with: NSRange(location: beforeStart, length: range.location - beforeStart)).lowercased()
        let afterStart = range.location + range.length
        let afterLength = min(20, nsMessage.length - afterStart)
        let after = afterLength > 0
            ? nsMessage.substring(with: NSRange(location: afterStart, length: afterLength)).lowercased()
            : ""

        var score = 0
        let beforeTxn = nearestKeywordDistance(in: before, keywords: transactionAmountKeywords, fromEnd: true)
        let beforeBalance = nearestKeywordDistance(in: before, keywords: balanceKeywords, fromEnd: true)
        if let txn = beforeTxn, let balance = beforeBalance {
            score += txn < balance ? 50 : -80
        } else if beforeTxn != nil {
            score += 50
        } else if beforeBalance != nil {
            score -= 80
        }
        let afterTxn = nearestKeywordDistance(in: after, keywords: transactionAmountKeywords, fromEnd: false)
        let afterBalance = nearestKeywordDistance(in: after, keywords: balanceKeywords, fromEnd: false)
        if let txn = afterTxn, let balance = afterBalance {
            score += txn < balance ? 15 : -20
        } else if afterTxn != nil {
            score += 15
        } else if afterBalance != nil {
            score -= 20
        }
        // Round15 糧單／出糧通知：同一訊息有底薪、扣除強積金／薪俸稅、
        // 實收三個金額嗰陣，入帳金額係實收（淨額），唔係底薪或者扣除額。
        // 標籤要睇邊個離金額最近，唔可以逐個標籤獨立加減分：實收金額
        // 之前 24 字同時有上一筆嘅「扣除…」同貼住自己嘅「實收」，
        // +40 同 -40 互相抵消，而底薪冇扣分，結果底薪（75 分）贏實收
        // （73 分）。改做最近標籤決勝：實收貼住金額就只加分，扣除／
        // 底薪貼住金額就只扣分；標籤離金額超過 12 字當唔係呢個金額
        // 嘅標籤（例如實收喺前、供款喺後，實收唔可以幫供款額加分）。
        // 底薪只喺訊息同時寫明實收嗰陣先扣分：冇實收嗰陣基本薪金
        // 本身就係入帳金額，唔好扣。淨係得扣除額一個金額嗰陣
        // （自僱強積金扣賬）分數仍然 > 0，照入帳。
        // Round22：油站／易通行月結一樣——原價／總額、折扣、實付
        // 三個金額嗰陣，入帳係實付，唔係原價或者折扣額。
        // Round23：按揭供款明細一樣——本金／利息分拆、尚欠本金
        // 幾百萬、總供款／每月供款三類金額嗰陣，入帳係每月供款
        // 總額，唔係本金或者利息其中一截，更唔係尚欠本金。
        // Round21：平台結算同糧單一樣——總收入／扣除平台抽佣／實收
        // 三個金額嗰陣，入帳係實收（結算金額），唔係總收入或者抽佣額。
        let netPayKeywords = ["實收", "實付", "淨薪", "淨金額", "淨收入", "淨額",
                              "結算金額", "net pay", "net salary", "net amount",
                              "net earnings", "net payout", "payout amount",
                              // Round23：供款總額標籤同實付一樣加分。
                              "總供款", "供款總額", "每月供款", "每月還款",
                              "還款總額", "月供金額",
                              "monthly repayment", "total repayment",
                              // Round24：投資總額標籤同實付一樣加分
                              // （應付總額／派息總額／本息總額先係
                              // 真正搬移／入賬嗰筆，唔係佣金分拆）。
                              "應付總額", "成交總額", "總成交金額",
                              "派息總額", "股息總額", "實收股息",
                              "淨派息", "本息總額", "到期總額",
                              // Round25：酒席明細每圍價／總額／訂金／
                              // 尚欠尾款三四個金額嗰陣，入帳係實際
                              // 俾咗嘅訂金或者尾款，唔係每圍價、
                              // 總額或者尚欠嗰截。
                              "訂金", "尾款", "已付訂金", "已付金額",
                              // Round26：託嬰／月子中心明細
                              // 按金同訂金一樣係實際俾咗嗰筆。
                              "按金", "已付按金",
                              // Round28：強積金提取明細入帳係
                              // 提取金額，唔係累算權益／剩餘
                              // 結餘；年金明細入帳係每月年金，
                              // 唔係保費總額。
                              "提取金額", "提取總額", "每月年金",
                              "年金派發金額",
                              // Round29：緊急基金明細入帳係
                              // 存入／提取嗰筆，唔係目標金額／
                              // 結餘快照。
                              "存入緊急基金", "撥入緊急基金",
                              "緊急基金存入金額", "存入應急基金",
                              "緊急基金提取金額",
                              // Round30：貸款還款明細入帳係
                              // 本期還款總額，唔係本金／利息
                              // 分拆或者尚欠結餘。
                              "本期還款", "還款金額", "供款金額",
                              "分期金額", "貸款還款金額",
                              "repayment amount",
                              // Round31：捐款明細入帳係本月／
                              // 今期捐款，唔係累計捐款總額。
                              "捐款金額", "本月捐款", "今期月捐",
                              "月捐金額", "donation amount",
                              // Round33：退租按金明細入帳係實退
                              // 嗰筆，唔係按金總額／扣除清潔費。
                              "實退", "退回金額", "按金退回金額",
                              // Round66：部分退款／沖正／拒付
                              // 明細入帳係退款／沖正／拒付嗰截，
                              // 唔係原交易全額。
                              "部分退款", "退款金額", "沖正金額",
                              "拒付金額", "partial refund",
                              "refund amount", "chargeback amount",
                              "reversal amount",
                              // Overnight round57：寬減抵扣後
                              // 實際繳付嗰截先係俾出去嘅錢，
                              // 唔係寬減額。
                              "實際繳付", "實際付款", "實繳"]
        let fullLower = (nsMessage as String).lowercased()
        let hasNetPayLabel = containsAny(fullLower, netPayKeywords)
        // Round30：貸款還款總額標籤同按揭供款總額一樣，
        // 本金／利息分拆要扣分。
        let hasMortgageTotalLabel = containsAny(fullLower, [
            "總供款", "供款總額", "每月供款", "每月還款", "還款總額",
            "月供金額", "monthly repayment", "total repayment",
            "本期還款", "還款金額", "供款金額", "分期金額",
            "貸款還款金額", "repayment amount"
        ])
        let hasInvestmentTotalLabel = containsAny(fullLower, [
            "應付總額", "成交總額", "總成交金額", "派息總額",
            "股息總額", "實收股息", "淨派息", "本息總額", "到期總額"
        ])
        // Round25：有訂金／尾款標籤嗰陣，每圍／每席價先扣分；
        // 淨係得「每圍」一個金額嗰陣由通知判斷處理，唔扣。
        let hasWeddingDepositLabel = containsAny(fullLower, [
            "訂金", "尾款", "已付金額"
        ])
        // Round25：尾款明細「已付訂金 HKD 20,000，尾款
        // HKD 237,760 已付款」入面，已付訂金係之前俾咗嘅舊數，
        // 今次入帳係尾款；有尾款＋明確完成字眼嗰陣，已付訂金
        // 標籤扣分（排喺訂金加分之前，距離相同先贏）。
        let hasPaidTailLabel = fullLower.contains("尾款")
            && containsAny(fullLower, ["已付款", "付款成功",
                                       "已扣賬", "已扣款"])
        // Round66：有部分退款／沖正／拒付標籤嗰陣，原交易
        // 全額標籤扣分（原交易 HKD 100，部分退款 HKD 30
        // 入帳係 30）；冇退款生命週期字眼嗰陣原價照舊跟
        // 上面總額規則，唔喺度扣。
        let hasRefundLifecycleLabel = containsAny(fullLower, [
            "部分退款", "退款金額", "沖正", "拒付", "partial refund",
            "refund amount", "chargeback", "reversal"
        ])
        // Overnight round57：按金扣除費用後餘額已退回，
        // 入帳係退回餘額，唔係按金總額（按金標籤本身
        // +40 會令總額贏）；貸款已發放存入夾每月還款
        // 下月開始，入帳係貸款額，未來還款額唔加分。
        // 兩組排喺 netPayKeywords 之前，距離相同先贏。
        let hasDepositRefundBalance = containsAny(fullLower, [
            "餘額", "余额"
        ]) && containsAny(fullLower, [
            "已退回", "已退還", "退回戶口", "退回你的"
        ])
        let hasFutureRepaymentLabel = containsAny(fullLower, [
            "下月開始", "下月开始", "將於下月", "将于下月",
            "下期開始", "starts next month"
        ]) && containsAny(fullLower, [
            "每月還款", "每月供款", "monthly repayment"
        ])
        let labelGroups: [(keywords: [String], delta: Int)] = [
            // 餘額本身俾 balanceKeywords 扣 80 分，要
            // +120 先贏到按金總額（退回餘額唔係結餘快照）。
            (hasDepositRefundBalance ? ["餘額", "余额"] : [], 120),
            (hasDepositRefundBalance ? ["按金", "押金"] : [], -40),
            (hasFutureRepaymentLabel
                ? ["每月還款", "每月供款", "monthly repayment"]
                : [], -40),
            (hasRefundLifecycleLabel
                ? ["原交易", "原始交易", "原簽賬", "原消費", "原始金額",
                   "原金額", "original transaction", "original amount",
                   "purchase amount"]
                : [], -40),
            (hasPaidTailLabel ? ["已付訂金", "已付金額", "已付按金"] : [], -40),
            (netPayKeywords, 40),
            // Overnight round65：外幣兌換「已兌換 USD…扣除
            // HKD…」入帳係港幣扣賬額，扣除喺度唔係分拆
            // 扣除額，唔好俾下面 -40 拗到揀咗外幣嗰截。
            (containsAny(fullLower, ["兌換", "換匯", "唱錢",
                                     "currency exchange"])
                && !containsAny(fullLower, ["積分", "里數",
                                            "優惠券", "禮券"])
                ? ["扣除", "扣賬", "扣款"] : [], 40),
            // Overnight round73：海外簽賬揀咗港幣結算（DCC），
            // 入帳係港幣結算額，唔係外幣原額（JPY 45,800
            // 夾港幣結算 HKD 2,410.60 以前揀咗日圓腿）。
            (containsAny(fullLower, ["港幣結算", "港币结算",
                                     "以港幣結算", "hkd settlement",
                                     "settled in hkd"])
                ? ["港幣結算", "港币结算", "以港幣結算",
                   "hkd settlement", "settled in hkd"] : [], 40),
            (["扣除", "扣減", "平台抽佣", "抽佣", "折扣", "優惠金額",
                   "deduction", "deducted", "discount"], -40),
            (hasNetPayLabel
                ? ["基本薪金", "底薪", "基本工資", "總收入", "收入總額",
                   "結算總額", "原價", "總額", "gross pay", "gross salary",
                   "gross income", "gross earnings"]
                : [], -40),
            // Round23：有供款總額標籤嗰陣，本金／利息分拆先扣分；
            // 淨係得「按揭利息」一個金額嗰陣照入帳，唔扣。
            // Round24：定期存款本息總額一樣，本金／利息分拆扣分。
            (hasMortgageTotalLabel || hasInvestmentTotalLabel
                ? ["本金", "利息", "principal", "interest"]
                : [], -40),
            // Round24：有投資總額標籤嗰陣，佣金／印花稅／徵費／
            // 每股派息分拆先扣分；淨係得「證券佣金」一個金額
            // 嗰陣照入帳，唔扣。
            (hasInvestmentTotalLabel
                ? ["佣金", "印花稅", "徵費", "平台費", "存倉費",
                   "每股派息", "每股股息", "commission", "stamp duty"]
                : [], -40),
            // Round25：酒席每圍／每席價係單價，唔係俾咗嘅錢。
            (hasWeddingDepositLabel
                ? ["每圍", "每席", "圍價", "席價"]
                : [], -40),
            // Overnight round4 A14：手續費／服務費貼住嘅金額
            // 係費用分拆，唔係主交易額——「外幣簽賬手續費
            // HKD 2，簽賬 HKD 100」以前手續費行先兼有簽賬
            // 字眼加分，贏咗主簽賬額。淨係得手續費一個金額
            // 嗰陣扣完分仍然 > 0，照入帳。英文用複合詞／
            // 前置空格，唔好俾 coffee 入面嘅 fee 誤中。
            (containsAny(fullLower, ["簽賬", "簽帳", "消費",
                                     "spent", "charged",
                                     "purchase"])
                ? ["手續費", "服務費", "handling fee",
                   "service fee", "transaction fee", " fee "]
                : [], -40)
        ]
        var nearestLabel: (distance: Int, delta: Int)? = nil
        for group in labelGroups {
            guard let distance = nearestKeywordDistance(
                    in: before, keywords: group.keywords, fromEnd: true),
                  distance <= 12 else { continue }
            if nearestLabel == nil || distance < nearestLabel!.distance {
                nearestLabel = (distance, group.delta)
            }
        }
        if let nearestLabel = nearestLabel {
            score += nearestLabel.delta
        }
        // 越早出現越似交易金額（結餘通常喺後面），輕微加分做 tie-break。
        score += max(0, 10 - range.location / 20)
        return score
    }

    /// 一組關鍵字入面離金額最近嗰個嘅距離（字符數）：
    /// fromEnd = true 嗰陣 window 係金額之前嘅文字，距離由關鍵字尾計到 window 尾；
    /// 否則 window 係金額之後嘅文字，距離由 window 頭計到關鍵字頭。
    private static func nearestKeywordDistance(in window: String, keywords: [String], fromEnd: Bool) -> Int? {
        let nsWindow = window as NSString
        var nearest: Int? = nil
        for keyword in keywords {
            let found = fromEnd
                ? nsWindow.range(of: keyword, options: .backwards)
                : nsWindow.range(of: keyword)
            guard found.location != NSNotFound else { continue }
            let distance = fromEnd
                ? nsWindow.length - (found.location + found.length)
                : found.location
            if nearest == nil || distance < nearest! {
                nearest = distance
            }
        }
        return nearest
    }

    private static func normalizeCurrency(_ token: String) -> (code: String, ambiguous: Bool) {
        switch token.uppercased() {
        case "HKD", "HK$", "港幣", "港元", "$", "＄":
            // 香港情境下，單獨「$」預設當港幣。
            return ("HKD", false)
        case "USD", "US$", "美元":
            return ("USD", false)
        case "JPY", "日圓", "日元", "円":
            return ("JPY", false)
        case "CNY", "RMB", "人民幣":
            return ("CNY", false)
        case "KRW", "韓元", "韓圜", "₩", "원":
            return ("KRW", false)
        case "THB", "泰銖", "泰幣", "฿", "บาท":
            return ("THB", false)
        case "EUR", "€", "歐元":
            return ("EUR", false)
        case "GBP", "£", "英鎊":
            return ("GBP", false)
        case "TWD", "NT$", "新台幣", "台幣":
            return ("TWD", false)
        case "SGD", "S$", "新加坡元", "坡幣":
            return ("SGD", false)
        case "MOP", "澳門幣", "澳門元":
            return ("MOP", false)
        case "AUD", "A$", "澳元", "澳幣":
            return ("AUD", false)
        case "CAD", "C$", "加元", "加幣":
            return ("CAD", false)
        case "NZD", "NZ$", "紐元", "紐幣":
            return ("NZD", false)
        case "CHF", "瑞士法郎":
            return ("CHF", false)
        case "MYR", "馬幣", "RM":
            return ("MYR", false)
        case "PHP", "₱", "披索":
            return ("PHP", false)
        case "IDR", "印尼盾", "RP":
            return ("IDR", false)
        case "VND", "₫", "越南盾":
            return ("VND", false)
        case "INR", "₹", "盧比":
            return ("INR", false)
        case "AED", "迪拉姆":
            return ("AED", false)
        case "SEK":
            return ("SEK", false)
        case "NOK":
            return ("NOK", false)
        case "DKK":
            return ("DKK", false)
        case "PLN":
            return ("PLN", false)
        case "CZK":
            return ("CZK", false)
        case "HUF":
            return ("HUF", false)
        case "TRY":
            return ("TRY", false)
        case "ZAR":
            return ("ZAR", false)
        case "MXN":
            return ("MXN", false)
        case "BRL":
            return ("BRL", false)
        case "SAR":
            return ("SAR", false)
        case "QAR":
            return ("QAR", false)
        case "LKR":
            return ("LKR", false)
        case "PKR":
            return ("PKR", false)
        case "BDT":
            return ("BDT", false)
        case "MMK":
            return ("MMK", false)
        case "KHR":
            return ("KHR", false)
        case "BND":
            return ("BND", false)
        case "KWD":
            return ("KWD", false)
        case "BHD":
            return ("BHD", false)
        case "OMR":
            return ("OMR", false)
        case "¥", "￥":
            // ¥／￥（全形）可以係日圓或者人民幣，預設日圓但標記待確認。
            // Round16：以前 pattern 冇 ￥，「簽賬 ￥12,800」成條搵唔到金額。
            return ("JPY", true)
        case "蚊":
            // Overnight round4 A12：「100蚊」廣東話簡寫，
            // 香港情境預設港幣但標記待確認（同「元」一致）。
            return ("HKD", true)
        case "元":
            // 「元」可以係港元／人民幣，香港情境預設港幣但標記待確認。
            return ("HKD", true)
        default:
            return ("HKD", true)
        }
    }

    private static func minorUnits(amountToken: String, currencyCode: String) -> Int? {
        var cleaned = amountToken.replacingOccurrences(of: ",", with: "")
        // Overnight round21：VND／IDR 點千分位（1.500.000）
        // 啲點係千分位唔係小數點，成串剝走先俾 Decimal；
        // 單點小數（VND 100.50）唔符合每組 3 位，照舊當小數。
        if currencyCode == "VND" || currencyCode == "IDR",
           cleaned.range(of: "^[0-9]{1,3}(\\.[0-9]{3})+$",
                         options: .regularExpression) != nil {
            cleaned = cleaned.replacingOccurrences(of: ".", with: "")
        }
        // Overnight Part A A1：子單位金額「.50」補返開頭 0
        // 先俾 Decimal，唔靠 Decimal(string:) 對開頭小數點
        // 嘅寬容程度。
        if cleaned.hasPrefix(".") { cleaned = "0" + cleaned }
        guard let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        // Parser round9：日圓／韓元／越南盾／印尼盾冇
        // 小數位（以前 VND／IDR 當 100 進制，金額大咗
        // 100 倍）；科威特／巴林／阿曼第納爾里亞爾係
        // 3 位小數（1000 進制）；其餘新旅行貨幣同港幣
        // 一樣 2 位小數。Overnight Part C C1 起小數位
        // 定義搬去 CurrencyMinorUnits，換算／顯示共用
        // 同一份，唔再各寫一份對唔上。
        let exponent = CurrencyMinorUnits.exponent(for: currencyCode)
        var scaled = value
        for _ in 0..<exponent { scaled *= 10 }
        // 超大金額（minor units 超過一萬億，即港幣一百億以上）多數係
        // 誤讀／詐騙數字，拒絕成個候選，避免 NSDecimalNumber 溢出誤讀。
        guard scaled <= Decimal(1_000_000_000_000) else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    // MARK: - 方向

    /// Round21：自由工作／gig 強收入用詞（本身就講明係收入）。
    /// 以前兼職收入／稿費／版稅／平台結算／車手收入入賬全部跌做
    /// 「其他」，外賣平台車手收入仲俾商戶表搶做餐飲、Uber 司機
    /// 收入搶做交通。同獎學金／福利金一樣歸薪金分類，唔開新分類；
    /// 分類／方向／收入判斷／金額計分共用（經 salaryKeywords）。
    /// 裸「兼職／自由工作／設計費／尾款／訂金」唔入呢度——俾錢請人
    /// 做嘢嗰陣係支出，見 freelancerFeeKeywords。
    private static let freelancerIncomeKeywords = [
        "兼職收入", "兼職工資", "自由工作收入", "接案收入", "斜槓收入",
        "稿費", "版稅",
        "設計費收入", "顧問費收入", "翻譯費收入", "攝影費收入",
        "項目收入", "服務收入", "工程收入", "平台結算", "結算收入",
        "車手收入", "送遞員收入", "外賣員收入", "騎手收入",
        "司機收入", "跑單收入", "接單收入", "送遞收入",
        "日薪", "時薪", "散工收入", "臨時工收入",
        "網店收入", "銷售收入", "直播收入", "打賞收入",
        "訂金收入", "尾款收入", "貨款收入",
        "freelance income", "gig income", "rider earnings",
        "driver earnings", "platform payout", "payout",
        "royalty", "royalties", "part-time income", "part time income"
    ]

    /// Round21：闊義服務費／項目用詞——入賬嗰陣係自由工作收入，
    /// 付款嗰陣係請人做嘢嘅支出，方向由最近方向詞決定，分類
    /// 跟方向拗（parse 分類覆寫＋classify 收入字眼預檢）。
    private static let freelancerFeeKeywords = [
        "設計費", "顧問費", "翻譯費", "攝影費", "剪片費", "演出費",
        "講座費", "製作費", "項目費",
        "尾款", "訂金", "貨款", "兼職", "自由工作", "接案",
        "freelance", "upwork", "fiverr", "hellotoby"
    ]

    /// Round21：自由工作營運開支用詞，歸雜費（唔開新分類）。
    /// 利得稅／自僱強積金唔入呢度——跟 Round15 慣例歸「其他」。
    /// 軟件訂閱歸訂閱、攝影器材歸購物、電單車歸交通，見商戶表。
    private static let gigBusinessExpenseKeywords = [
        "平台抽佣", "抽佣", "平台佣金", "平台服務費", "交易手續費",
        "商業登記", "公司註冊", "會計師", "會計服務", "審計費",
        "報稅服務", "共享工作空間", "coworking", "co-working",
        "工作室租金", "商務中心", "外判費", "分包費", "兼職人工",
        "設計費", "顧問費", "翻譯費", "攝影費", "剪片費", "演出費",
        "講座費", "製作費", "廣告費", "推廣費", "名片印刷", "印刷費", "包裝物料",
        "寄貨費", "外賣袋", "保溫袋", "車手裝備", "送遞裝備", "頭盔",
        "upwork", "fiverr", "hellotoby"
    ]

    /// Round22：香港車主養車開支用詞，全部歸「交通」（唔開新分類，
    /// 同停車場／隧道／油站既有慣例一致）。以前牌費／車保／驗車／
    /// 車房維修／電動車充電／違泊罰款／月租車位全部跌做「其他」，
    /// 車保仲俾家居「保險」搶走、汽車美容俾「美容」搶走。
    /// 唔用裸「汽車／充電／維修／罰款／保養」做關鍵字：汽車雜誌、
    /// 手機充電器、家居維修、圖書館罰款、美容保養都唔係養車開支，
    /// 只認明確複合詞／油站車行品牌（唔用裸 audi／diesel／avis，
    /// audio／服裝品牌／人名／espresso 會誤中）。
    private static let carExpenseKeywords = [
        // 油費／電動車充電
        "加油", "入油", "油費", "燃油費", "電油", "柴油", "油站",
        "petrol", "shell", "caltex", "esso hk", "esso oil", "sinopec",
        "中石化", "中國石化", "蜆殼油站",
        "電動車充電", "私家車充電", "汽車充電", "充電樁", "充電站",
        "ev charging", "supercharger", "tesla charging",
        // 停車／車位
        "停車場", "停車費", "泊車費", "時租停車", "停車", "泊車",
        "月租車位", "車位租金", "車位管理費", "車位", "咪錶",
        "car park", "carpark", "wilson parking", "威信停車場",
        // 隧道／道路收費／跨境
        "隧道費", "隧道", "易通行", "hketoll", "autotoll", "快易通",
        "橋費", "道路收費", "高速費", "港珠澳大橋", "港車北上",
        "澳車北上", "tunnel toll", "toll fee",
        // 牌費／登記／運輸署
        "牌費", "車牌費", "車輛牌照", "行車證", "車輛續牌",
        "私家車牌費", "運輸署", "車輛登記", "汽車首次登記稅",
        "首次登記稅", "車輛轉名", "vehicle licence", "vehicle license",
        // 車保（排喺家居一般保險之前判，見 classify 預檢）
        "車保", "汽車保險", "車輛保險", "私家車保險", "第三者保險",
        "motor insurance", "car insurance",
        // 維修保養／驗車／洗車
        "車房", "汽車維修", "車輛維修", "整車費", "驗車",
        "車輛年檢", "汽車年檢", "換機油", "更換機油", "機油",
        "輪胎", "車胎", "換胎", "補胎", "四輪定位",
        "汽車保養", "車輛保養", "洗車", "汽車美容", "汽車打蠟",
        "汽車鍍膜", "車身維修", "車身噴油", "汽車零件", "車用配件",
        "行車紀錄儀", "車cam", "dashcam", "汽車電池", "車用電池",
        "拖車費", "拖車", "道路救援",
        // 罰款（明確交通罰款先入，圖書館罰款唔中）
        "罰單", "違例泊車", "違泊", "抄牌", "定額罰款",
        "交通罰款", "交通違例", "超速罰款", "衝紅燈罰款",
        // 租車／車貸／車行品牌
        "租車", "汽車租賃", "car rental", "hertz",
        "車貸", "汽車貸款", "供車", "汽車分期",
        "tesla", "toyota", "豐田", "honda", "本田", "nissan", "日產",
        "bmw", "寶馬", "mercedes", "平治", "audi hk", "奧迪",
        "byd", "比亞迪", "現代汽車", "起亞汽車", "大眾汽車",
        "皇冠車行", "大昌行汽車"
    ]

    /// Round23：香港業主／按揭開支用詞，全部歸「家居水電」
    /// （唔開新分類，同供樓／按揭／管理費／差餉既有慣例一致）。
    /// 以前按揭保險／火險俾一般保險分類啱啱好歸家居，但裝修費／
    /// 大廈維修／強制驗樓／地產佣金／買樓律師費／印花稅／收租
    /// 全部跌做「其他」，按揭還款仲俾判做信用卡還款轉賬。
    /// 唔用裸「樓／地產／律師／維修／清潔／首期」做關鍵字：
    /// 樓梯、地產股、一般律師費、手機維修、汽車首期都唔係
    /// 業主開支，只認明確複合詞（手機維修 Round64 起歸購物，
    /// 見 dailyRepairCategory，唔係其他、更唔係家居）。
    /// 傢俬／家居用品照歸購物
    /// （商戶表購物排先），唔入呢度。
    private static let homeownerExpenseKeywords = [
        // 按揭供款／利息／保險／費用
        "供樓", "按揭供款", "按揭還款", "按揭利息", "按揭保費",
        "按揭保險", "樓按", "房屋貸款", "住屋貸款", "按揭",
        "轉按手續費", "轉按回贈", "按揭回贈", "加按", "二按",
        "提前還款罰息", "逾期罰息", "罰息", "贖樓",
        "按揭申請費", "按揭手續費", "物業估價費", "估價費",
        "香港按揭證券", "按證保險", "hkmc",
        "mortgage", "home loan", "housing loan",
        // 買樓交易成本
        "買樓律師費", "樓宇買賣律師費", "物業買賣律師費",
        "地產佣金", "地產代理佣金", "物業代理佣金", "地產代理", "物業代理",
        "印花稅", "買樓首期", "物業首期", "樓宇首期",
        "買樓訂金", "物業訂金", "臨時買賣合約", "樓宇尾款",
        "stamp duty",
        // 大廈／物業管理
        "物業管理費", "物業管理", "管理費", "業主立案法團",
        "法團費", "大廈維修", "樓宇維修", "維修基金",
        "強制驗樓", "驗樓費", "驗樓", "大廈保險", "火險",
        "家居保險", "住宅保險", "差餉", "地租",
        "property management", "management fee",
        // 住宅維修／裝修／家居服務
        "家居維修", "住宅維修", "裝修費", "裝修工程", "裝修公司",
        "室內裝修", "冷氣維修", "冷氣清洗", "漏水維修",
        "水喉維修", "通渠", "開鎖服務", "家居滅蟲", "滅蟲服務",
        "家居清潔", "鐘點清潔", "外傭中介費", "家傭", "外傭",
        "renovation",
        // 業主收租（收入方向，分類同家居開支一樣歸家居水電）
        "收租", "租金收入", "租客租金", "rental income"
    ]

    /// Round23：業主收租收入用詞。以前「收租 HKD 12,000」冇
    /// 方向詞會變轉賬＋待確認，捷徑 fallback 仲會當支出。
    private static let rentalIncomeKeywords = [
        "收租", "租金收入", "租客租金", "收到租金",
        "rental income", "rent received"
    ]

    /// Round23 補漏：按揭／轉按回贈係銀行俾業主嘅收入（分類跟
    /// 家居，見 homeownerExpenseKeywords），同收租一樣係收入
    /// 方向詞、唔係消費商戶。以前分類表有佢但已知商戶表冇，
    /// 「按揭回贈 HKD 20,000 已入賬」抽唔到商戶跌做未知商戶；
    /// 淨加商戶表又會俾商戶名入面嘅「按揭」判做已知消費商戶，
    /// 捷徑 fallback 拎裸標題「按揭回贈」嗰陣會變支出，所以
    /// 收入詞同消費商戶排除要一齊加（跟收租先例）。
    private static let mortgageCashbackKeywords = [
        "按揭回贈", "轉按回贈"
    ]

    /// Round24：香港投資收入用詞（股息／派息／債券票息／基金
    /// 分派／定期存款利息），同強積金／稅務一樣歸「其他」，
    /// 唔開新分類。以前「股息 HKD 500」冇方向詞會變轉賬＋
    /// 待確認，「定期存款利息」靠裸「利息」先入到收入。
    /// 唔用裸「利息／分派」：按揭利息係家居開支、孖展利息係
    /// 投資費用，只認明確複合詞。
    private static let investmentIncomeKeywords = [
        "股息", "派息", "收息", "債券利息", "票息", "基金分派",
        "單位信託分派", "定期存款利息", "存款利息", "到期利息",
        "利息收入",
        "投資收入", "dividend", "dividends", "interest income",
        "coupon payment", "fund distribution"
    ]

    /// Round24：投資費用用詞（證券佣金／平台費／存倉費／徵費／
    /// 孖展利息），歸「其他」支出。以前「證券佣金」俾「佣金」
    /// 薪金關鍵字判做收入、「基金管理費」俾「管理費」判做
    /// 家居、「股票印花稅」俾業主印花稅判做家居、「孖展利息」
    /// 俾「利息」判做收入。唔用裸「佣金／平台費／管理費」：
    /// 地產佣金歸家居、平台服務費歸雜費、物業管理費歸家居。
    private static let investmentFeeKeywords = [
        "證券佣金", "股票佣金", "交易佣金", "經紀佣金",
        "證券平台費", "交易平台費", "平台使用費",
        "存倉費", "託管費", "交易徵費", "證監會徵費", "徵費",
        "股票印花稅", "證券印花稅", "孖展利息", "融資利息",
        "基金管理費", "認購手續費", "新股手續費", "轉倉費",
        "交收費", "證券手續費", "投資費用",
        "brokerage commission", "commission charge", "platform fee",
        "custody fee", "margin interest", "transaction levy"
    ]

    /// Round24：買入投資用詞——本金由銀行搬去證券戶口／定期
    /// 存款，係資產搬移唔係消費（同 Round16 外幣兌換先例）：
    /// 當轉賬，唔入支出統計，唔係買一次股票成個月支出爆數。
    /// 唔用裸「買入／認購／基金」：買入日用品、認購課程、
    /// 維修基金都唔係投資，只認明確複合詞；強積金基金轉換
    /// 另有判斷排除（見 investmentKind）。
    private static let investmentBuyKeywords = [
        "買入股票", "購入股票", "買股票", "股票買入", "買入成交",
        "買入港股", "買入美股", "買入etf", "購入etf",
        "買入基金", "認購基金", "申購基金", "基金認購", "基金申購",
        "月供股票", "月供基金", "股票月供", "基金月供",
        "基金訂閱", "股票訂閱",
        "認購新股", "新股認購", "抽新股", "ipo認購", "認購ipo",
        "新股中籤", "中籤扣款", "供股付款", "供股認購",
        "買入債券", "認購債券", "債券認購", "ibond認購",
        "認購ibond", "綠色債券認購", "認購綠色債券",
        "開立定期存款", "存入定期存款", "定期存款存入",
        "證券戶口入金", "證券入金", "入金證券戶口",
        "轉入證券戶口", "轉入證券賬戶", "轉入證券帳戶",
        "買入加密貨幣", "購入加密貨幣", "加密貨幣買入",
        "買入btc", "買入eth", "買入比特幣", "買入以太幣",
        "bought shares", "buy order executed", "purchase of shares",
        "subscribed to shares", "ipo subscription"
    ]

    /// Round24：賣出投資用詞——本金由證券戶口／定期存款搬返
    /// 銀行，係資產搬移唔係收入（賣股收到錢唔係賺咗成筆）。
    /// 新股未中籤退款一樣係凍結資金搬返，唔係收入。唔用裸
    /// 「賣出／贖回／退款」：賣出二手嘢、一般退款照舊處理。
    private static let investmentSellKeywords = [
        "賣出股票", "出售股票", "賣股票", "股票賣出", "賣出成交",
        "賣出港股", "賣出美股", "賣出etf", "賣出基金",
        "贖回基金", "基金贖回", "贖回單位信託",
        "賣出債券", "債券到期本金", "定期存款到期本金",
        "定期存款本息", "本息總額",
        "新股退款", "認購退款", "未中籤退款", "ipo退款",
        "證券戶口出金", "證券出金", "出金至銀行",
        "轉出證券戶口", "轉出證券賬戶", "轉出證券帳戶",
        "賣出加密貨幣", "出售加密貨幣", "加密貨幣賣出",
        "賣出btc", "賣出eth", "賣出比特幣", "賣出以太幣",
        "債券到期贖回", "債券贖回", "贖回債券",
        "sold shares", "sell order executed", "sale of shares",
        "fund redemption", "redeemed fund", "ipo refund"
    ]

    /// Round24：香港常用證券行／投資平台商戶名。商戶係呢啲
    /// 嗰陣，全文嘅股息／佣金／買賣先歸投資（「其他」），
    /// 唔俾薪金／家居關鍵字搶走。唔用裸「老虎／盈透」以外
    /// 嘅短名：老虎堂係奶茶店，只認「老虎證券」。
    private static let investmentBrokerKeywords = [
        "富途", "futu", "moomoo", "老虎證券", "tiger brokers",
        "盈透", "interactive brokers", "ibkr", "耀才證券",
        "輝立證券", "致富證券", "華盛證券", "長橋證券",
        "longbridge", "雪盈證券", "微牛", "webull",
        "嘉信理財", "charles schwab", "firstrade",
        "證券戶口", "證券賬戶", "證券帳戶", "securities account",
        "brokerage account"
    ]

    /// Round24：投資分類預檢用詞（收入＋費用＋買賣＋證券行，
    /// 再加明確投資名詞）。唔入裸「基金／利息／佣金」，
    /// 理由見上面各表註解。
    private static let investmentCategoryKeywords =
        investmentIncomeKeywords + investmentFeeKeywords
        + investmentBuyKeywords + investmentSellKeywords
        + investmentBrokerKeywords
        + ["股票", "港股", "美股", "etf", "債券", "新股", "孖展",
           "定期存款", "單位信託", "股票基金", "債券基金",
           "基金單位", "ibond", "綠色債券"]

    /// 投資分類關鍵字比對：裸「etf」只認獨立出現（前後唔係
    /// 英文字母），唔可以子串誤中「netflix」入面嘅 etf，將
    /// Netflix 訂閱搶做「其他」。「盈富ETF／ETF基金／買入 ETF」
    /// 前後係中文或者空白，照認；其餘關鍵字照舊子串比對。
    private static func containsInvestmentCategoryKeyword(
        in text: String
    ) -> Bool {
        investmentCategoryKeywords.contains { keyword in
            guard keyword == "etf" else { return text.contains(keyword) }
            var searchRange = text.startIndex..<text.endIndex
            while let range = text.range(of: keyword, range: searchRange) {
                let beforeIsASCIILetter = range.lowerBound > text.startIndex
                    && text[text.index(before: range.lowerBound)].isASCII
                    && text[text.index(before: range.lowerBound)].isLetter
                let afterIsASCIILetter = range.upperBound < text.endIndex
                    && text[range.upperBound].isASCII
                    && text[range.upperBound].isLetter
                if !beforeIsASCIILetter && !afterIsASCIILetter {
                    return true
                }
                if range.upperBound >= text.endIndex { break }
                searchRange = range.upperBound..<text.endIndex
            }
            return false
        }
    }

    /// Round24：投資訊息方向種類。買賣本金係轉賬、股息利息
    /// 係收入、費用係支出，分類一律「其他」。
    private enum InvestmentKind {
        case buy, sell, income, fee
    }

    /// 判斷訊息係邊種投資交易，唔係投資訊息回 nil。
    /// 強積金（基金轉換／供款）同維修基金唔入呢度，照舊處理；
    /// 股票書／股票課程／炒股講座係教育消費，唔係買股票。
    /// 次序：買賣行先（成交明細同時有佣金／印花稅分拆，成筆
    /// 係本金搬移），之後收入（股息訊息順帶提扣除手續費，
    /// 成筆係收入），最後先費用。
    private static func investmentKind(in lower: String) -> InvestmentKind? {
        if containsAny(lower, ["強積金", "積金易", "mpf", "維修基金",
                               "按揭", "供樓", "樓按",
                               "股票書", "股票雜誌", "股票課程",
                               "炒股課程", "炒股講座", "投資課程",
                               "投資講座", "理財課程"]) {
            return nil
        }
        if containsAny(lower, investmentBuyKeywords) { return .buy }
        if containsAny(lower, investmentSellKeywords) { return .sell }
        if containsAny(lower, investmentIncomeKeywords) { return .income }
        if containsAny(lower, investmentFeeKeywords) { return .fee }
        return nil
    }

    /// Round24：投資轉賬嘅來源／目的地。買入：銀行 → 證券戶口
    /// （定期存款就銀行 → 定期存款）；賣出／贖回／退款：
    /// 證券戶口 → 銀行（定期到期就定期存款 → 銀行）。
    /// 唔係買賣本金回 nil，呼叫方用返原本推斷。
    private static func investmentTransferPair(
        in lower: String
    ) -> (source: String, destination: String)? {
        guard let kind = investmentKind(in: lower),
              kind == .buy || kind == .sell else { return nil }
        let isFixedDeposit = lower.contains("定期存款")
        if kind == .buy {
            return ("銀行", isFixedDeposit ? "定期存款" : "證券戶口")
        }
        return (isFixedDeposit ? "定期存款" : "證券戶口", "銀行")
    }

    /// Round25：香港婚禮開支用詞，全部歸「社交」（唔開新分類，
    /// 同人情／賀禮／飲宴既有慣例一致）：婚宴酒席、婚紗攝影、
    /// 婚戒、過大禮聘禮嫁妝、喜帖回禮、新娘化妝、姊妹裙、
    /// 婚車、證婚註冊、統籌佈置、蜜月。以前婚宴訂金俾「訂金」
    /// 判做雜費、酒樓商戶判做餐飲、婚禮攝影費判做雜費／薪金、
    /// 新娘化妝判做美容、婚車判做交通、其餘全部跌做其他。
    /// 唔用裸「婚／金飾／珠寶／酒店／機票」：離婚、一般金飾
    /// 購物、一般旅行都唔係婚禮開支，只認明確複合詞。
    private static let weddingExpenseKeywords = [
        "婚宴", "酒席", "喜宴", "婚禮", "結婚", "婚紗", "婚戒",
        "對戒", "求婚", "訂婚", "過大禮", "聘禮", "嫁妝",
        "龍鳳鐲", "裙褂", "喜帖", "喜餅", "回禮", "敬茶",
        "婚攝", "婚禮攝影", "新娘化妝", "姊妹裙", "兄弟禮服",
        "婚車", "證婚", "結婚註冊", "婚姻登記", "婚禮統籌",
        "婚禮佈置", "婚宴佈置", "婚禮場地", "蜜月",
        "人情", "禮金", "賀禮", "飲宴",
        "wedding", "bridal", "honeymoon"
    ]

    /// Round25：收到禮金／人情係收入，歸社交。裸「禮金／人情」
    /// 唔入呢度——俾人情／俾聘禮嗰陣係支出，方向由入賬／
    /// 退款等字眼決定（見 parse 婚禮覆寫）。
    private static let weddingIncomeKeywords = [
        "禮金收入", "收到禮金", "收禮金", "人情收入",
        "收到婚禮人情", "收到結婚禮金", "收到婚宴人情",
        "禮金已收到", "人情已收到", "已收到禮金", "已收到人情",
        "收到人情", "收人情", "結婚禮金收入", "婚禮禮金收入",
        "wedding gift received", "gift money received"
    ]

    private static let weddingCategoryKeywords =
        weddingExpenseKeywords + weddingIncomeKeywords

    /// Round25：婚禮訊息方向種類。開支係支出、收到禮金係收入，
    /// 分類一律「社交」。
    private enum WeddingKind {
        case expense, income
    }

    /// 判斷訊息係邊種婚禮交易，唔係婚禮訊息回 nil。
    /// 結婚紀念／週年晚餐係餐飲、婚禮雜誌／結婚書係教育、
    /// 離婚唔係結婚、婚禮儲蓄轉賬係自己戶口搬移、婚禮供應商
    /// 嘅「攝影費收入」係自由工作收入，全部唔入呢度。
    /// 商戶名優先：惠康買喜餅照歸超市、誠品買結婚書照歸
    /// 教育（跟 Round18–24 慣例）；酒樓／酒店收婚宴訂金
    /// 唔喺零售名單，照歸社交。
    private static func weddingKind(
        in lower: String, merchantLower: String = ""
    ) -> WeddingKind? {
        if containsAny(lower, ["結婚紀念", "結婚週年", "結婚周年",
                               "婚禮雜誌", "結婚雜誌", "離婚",
                               "婚禮儲蓄", "結婚儲蓄",
                               "婚禮基金", "結婚基金"]) {
            return nil
        }
        if containsAny(lower, ["費收入", "服務收入"]),
           !containsAny(lower, weddingIncomeKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, weddingCategoryKeywords) {
            return nil
        }
        if containsAny(lower, weddingIncomeKeywords) { return .income }
        if containsAny(lower, weddingExpenseKeywords) { return .expense }
        return nil
    }


    /// Round26：香港育兒開支用詞，唔開新分類，按性質分：
    /// 消耗品（奶粉／尿片／嬰兒用品）歸超市（跟 Round17／18／19
    /// 既有慣例）、產檢分娩兒科歸醫療、託嬰育嬰歸教育（跟
    /// 托兒／幼稚園一致）、陪月月子歸家居水電（跟家傭一致）、
    /// 滿月百日宴歸社交（跟滿月酒一致）、嬰兒車安全座椅等
    /// 用品歸購物、童裝歸服飾。以前嬰兒用品／產檢／託嬰／
    /// 陪月／百日宴全部跌做其他，陪月託嬰轉賬成功仲俾判做
    /// 自己戶口轉賬。唔用裸「BB／嬰兒／兒童／懷孕」：BBQ、
    /// 嬰兒書、兒童樂園都唔係育兒開支，只認明確複合詞。
    private static let babyMedicalKeywords = [
        "產檢", "產前檢查", "產前診斷", "婦產科", "母嬰健康院",
        "嬰兒疫苗", "兒童疫苗", "新生嬰兒檢查", "初生嬰兒檢查",
        "嬰兒檢查", "黃疸檢查", "分娩費", "分娩", "接生費",
        "剖腹產", "產後檢查", "哺乳顧問", "母乳顧問", "催乳",
        "通乳", "嬰兒醫療保險", "兒童醫療保險", "嬰兒保險",
        "兒童保險", "prenatal", "paediatric", "pediatric",
        "obstetric", "maternity ward"
    ]
    private static let babyEducationKeywords = [
        "託嬰", "托嬰", "育嬰園", "嬰兒園", "幼兒中心",
        "幼兒班", "幼兒教育", "學前班", "親子班", "早教班",
        "嬰兒游泳", "兒童託管", "蒙特梭利", "playgroup",
        "montessori", "nursery fee", "nursery school"
    ]
    private static let babyHomeKeywords = [
        "陪月", "月子中心", "月子餐", "產後護理中心",
        "產後護理", "坐月", "嬰兒保姆", "保姆費", "育嬰員",
        "confinement nanny", "postnatal care", "postpartum care"
    ]
    private static let babySocialKeywords = [
        "滿月酒", "滿月宴", "百日宴", "彌月酒", "滿月禮",
        "百日禮", "新生兒禮物", "嬰兒禮物"
    ]
    private static let babyShoppingKeywords = [
        "嬰兒車", "bb車", "兒童安全座椅", "安全座椅",
        "嬰兒床", "嬰兒揹帶", "吸奶器", "泵奶器",
        "嬰兒用品店", "嬰幼兒用品店", "母嬰店", "母嬰用品店",
        "荷花親子", "mothercare", "eugene baby",
        "bumps to babes", "baby stroller", "child car seat"
    ]
    private static let babyClothingKeywords = [
        "童裝", "嬰兒衫", "嬰兒服裝", "兒童服裝"
    ]
    private static let babySupermarketKeywords = [
        "奶粉", "尿片", "尿褲", "拉拉褲", "紙尿褲",
        "嬰兒濕巾", "嬰兒濕紙巾", "bb濕巾", "嬰兒食品",
        "副食品", "米糊", "果蓉", "嬰兒用品", "嬰幼兒用品",
        "母嬰用品", "bb用品", "奶樽", "奶嘴", "牙膠",
        "baby formula", "diaper", "diapers", "nappies"
    ]
    private static let babyOtherKeywords = [
        "出生登記", "出世紙"
    ]
    private static let babyExpenseKeywords =
        babyMedicalKeywords + babyEducationKeywords
        + babyHomeKeywords + babySocialKeywords
        + babyShoppingKeywords + babyClothingKeywords
        + babySupermarketKeywords + babyOtherKeywords

    /// Round26：生育津貼／育兒津貼／新生嬰兒獎勵金／產假
    /// 薪酬係收入，同津貼一樣歸薪金。裸「津貼」已喺薪金表，
    /// 呢度補冇津貼字眼嘅獎勵金同產假薪酬。
    private static let babyIncomeKeywords = [
        "生育津貼", "育兒津貼", "兒童津貼", "新生嬰兒獎勵金",
        "嬰兒獎勵金", "產假薪酬", "產假工資",
        "maternity allowance", "child allowance",
        "newborn baby bonus"
    ]

    private static let babyCategoryKeywords =
        babyExpenseKeywords + babyIncomeKeywords

    /// Round26：育兒訊息方向種類。開支係支出、生育津貼係
    /// 收入，分類按性質分（見 babyCategory）。
    private enum BabyKind {
        case expense, income
    }

    /// 判斷訊息係邊種育兒交易，唔係育兒訊息回 nil。
    /// 貓狗奶粉係寵物（雜費）、成人尿片營養奶粉係長者醫療、
    /// 育兒書／雜誌係教育、嬰兒攝影係攝影服務、育兒儲蓄係
    /// 自己戶口搬移、陪月員／託嬰供應商嘅「服務收入」係
    /// 自由工作收入、淨產假／育嬰假冇薪酬字眼唔係交易，
    /// 全部唔入呢度。商戶名優先：惠康買嬰兒車照歸超市、
    /// 萬寧買尿片照歸購物、誠品買育兒書照歸教育（跟
    /// Round18–25 慣例）；酒樓收百日宴、保險公司收嬰兒
    /// 醫療保險唔喺零售名單，照按育兒性質分類。
    private static func babyKind(
        in lower: String, merchantLower: String = ""
    ) -> BabyKind? {
        if containsAny(lower, ["貓奶粉", "狗奶粉", "寵物奶粉",
                               "寵物", "成人尿片", "成人紙尿",
                               "營養奶粉", "安素",
                               "育兒書", "嬰兒書", "育兒雜誌",
                               "親子雜誌", "嬰兒攝影",
                               "新生兒攝影", "育兒儲蓄",
                               "兒童儲蓄", "教育基金"]) {
            return nil
        }
        if containsAny(lower, ["產假", "育嬰假"]),
           !containsAny(lower, babyIncomeKeywords) {
            return nil
        }
        if containsAny(lower, ["費收入", "服務收入", "工作收入"]),
           !containsAny(lower, babyIncomeKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, babyCategoryKeywords) {
            return nil
        }
        if containsAny(lower, babyIncomeKeywords) { return .income }
        if containsAny(lower, babyExpenseKeywords) { return .expense }
        return nil
    }

    /// Round26：育兒分類按性質分。次序重要：嬰兒用品店
    /// （購物）贏嬰兒用品（超市）、嬰兒醫療保險（醫療）贏
    /// 一般保險（家居）、託嬰（教育）贏用品消耗品。
    private static func babyCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard babyKind(in: lower, merchantLower: merchantLower) != nil
        else { return nil }
        if containsAny(lower, babyIncomeKeywords) { return .salary }
        if containsAny(lower, babyMedicalKeywords) { return .medical }
        if containsAny(lower, babyEducationKeywords) { return .education }
        if containsAny(lower, babyHomeKeywords) { return .home }
        if containsAny(lower, babySocialKeywords) { return .social }
        if containsAny(lower, babyShoppingKeywords) { return .shopping }
        if containsAny(lower, babyClothingKeywords) { return .clothing }
        if containsAny(lower, babySupermarketKeywords) {
            return .supermarket
        }
        if containsAny(lower, babyOtherKeywords) { return .other }
        return nil
    }

    /// Round27：香港裝修開支用詞，唔開新分類，按性質分：
    /// 工程服務（裝修／翻新／室內設計／泥水油漆木工水電／
    /// 防水清拆／訂造廚櫃衣櫃／冷氣安裝／除甲醛入伙清潔）
    /// 歸家居水電（跟 Round23 裝修費／家居維修一致）；傢俬
    /// 建材零售（訂造傢俬／窗簾燈飾／建材五金／磁磚地板
    /// 潔具材料）歸購物（跟傢俬／家居用品一致）。以前得
    /// 「裝修費／裝修工程／室內裝修」認到，裸「裝修」、泥水
    /// 油漆、翻新、室內設計費全部跌做其他／雜費，裝修訂金
    /// 尾款轉賬成功仲俾判做自己戶口轉賬。唔用裸「設計／
    /// 工程／維修／清潔」：平面設計、手機維修、一般清潔都
    /// 唔係裝修（手機維修 Round64 起歸購物），只認明確複合詞
    /// （裸「裝修」本身夠明確，
    /// 雜誌／儲蓄排除喺 renovationKind 處理）。
    private static let renovationHomeKeywords = [
        "裝修", "翻新工程", "全屋翻新", "廚房翻新", "浴室翻新",
        "家居翻新", "住宅翻新", "翻新費",
        "室內設計", "interior design",
        "泥水", "油漆工程", "油漆費", "髹油", "木工",
        "水電工程", "水電安裝", "防水工程", "防水維修",
        "清拆", "拆牆", "廚櫃", "衣櫃訂造", "訂造衣櫃",
        "地板工程", "鋪地板", "磁磚工程", "鋪磚",
        "潔具安裝", "冷氣安裝", "鋁窗工程", "換鋁窗",
        "鐵閘", "入伙清潔", "裝修後清潔", "除甲醛",
        "判頭費", "裝修師傅", "裝修貸款還款", "裝修貸款供款",
        "renovation", "home renovation", "kitchen renovation",
        "bathroom renovation", "waterproofing"
    ]
    /// 商戶表／全文規則用嘅家居裝修表：唔入裸「裝修」，
    /// 唔係「裝修雜誌／裝修儲蓄」會俾表搶做家居（真裝修
    /// 由 classify 裝修預檢按 renovationKind 分類，排除
    /// 雜誌／儲蓄喺嗰度處理）。
    private static let renovationHomeTableKeywords =
        renovationHomeKeywords.filter { $0 != "裝修" }
    private static let renovationShoppingKeywords = [
        "訂造傢俬", "傢俬訂造", "訂造家具", "窗簾", "燈飾",
        "地毯", "沙發", "床褥", "建材", "五金",
        "磁磚", "地板", "油漆", "潔具", "浴缸", "座廁",
        "馬桶", "花灑", "水龍頭", "門鎖",
        "curtain", "curtains", "sofa", "mattress", "tiles"
    ]
    private static let renovationExpenseKeywords =
        renovationHomeKeywords + renovationShoppingKeywords

    /// Round27：裝修津貼／資助係收入，同津貼一樣歸薪金。
    /// 裸「津貼」已喺薪金表，呢度補冇津貼字眼嘅資助同
    /// 樓宇維修津貼複合詞。
    private static let renovationIncomeKeywords = [
        "裝修津貼", "裝修資助", "樓宇維修津貼", "維修津貼",
        "樓宇更新資助", "市建局資助",
        "renovation subsidy", "renovation grant"
    ]

    private static let renovationCategoryKeywords =
        renovationExpenseKeywords + renovationIncomeKeywords

    /// Round27：裝修訊息方向種類。開支係支出、津貼資助係
    /// 收入，分類按性質分（見 renovationCategory）。
    private enum RenovationKind {
        case expense, income
    }

    /// 判斷訊息係邊種裝修交易，唔係裝修訊息回 nil。
    /// 裝修雜誌／書／課程係教育消費、裝修儲蓄係自己戶口
    /// 搬移、裝修公司／設計師嘅「服務收入」係自由工作
    /// 收入、汽車裝修唔係家居裝修，全部唔入呢度。
    /// 商戶名優先：IKEA／實惠買窗簾、豐澤收冷氣安裝、
    /// 誠品買裝修書照跟商戶表（跟 Round18–26 慣例）；
    /// 窗簾店／建材店商戶名本身中裝修字眼，照按性質分類。
    private static func renovationKind(
        in lower: String, merchantLower: String = ""
    ) -> RenovationKind? {
        if containsAny(lower, ["裝修雜誌", "裝修書", "裝修課程",
                               "裝修講座", "室內設計課程",
                               "裝修儲蓄", "裝修基金",
                               "汽車裝修", "車身裝修"]) {
            return nil
        }
        // Round36 compile sweep 修 Round35：防褥瘡床褥含
        // 裸「床褥」裝修購物詞、護理床／扶手安裝／樂齡
        // 家居改裝係護老醫療，唔俾裝修預檢搶先分類做
        // 購物／家居（classify 裝修預檢排喺護老預檢之前，
        // category(merchant:) 以前答錯，parse 靠覆寫先啱）。
        if containsAny(lower, ["防褥瘡", "護理床", "醫療床",
                               "扶手安裝", "樂齡家居改裝",
                               "長者家居改裝", "樂齡改裝"]) {
            return nil
        }
        if containsAny(lower, ["費收入", "服務收入", "工作收入",
                               "工程收入"]),
           !containsAny(lower, renovationIncomeKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, renovationCategoryKeywords) {
            return nil
        }
        if containsAny(lower, renovationIncomeKeywords) { return .income }
        if containsAny(lower, renovationExpenseKeywords) { return .expense }
        return nil
    }

    /// Round27：裝修分類按性質分。次序重要：油漆工程／
    /// 磁磚工程／潔具安裝（家居）贏油漆／磁磚／潔具材料
    /// （購物）、津貼資助（薪金）贏工程字眼。
    private static func renovationCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard renovationKind(in: lower, merchantLower: merchantLower) != nil
        else { return nil }
        if containsAny(lower, renovationIncomeKeywords) { return .salary }
        if containsAny(lower, renovationHomeKeywords) { return .home }
        if containsAny(lower, renovationShoppingKeywords) {
            return .shopping
        }
        return nil
    }

    /// Round27：裝修貸款還款用詞（同按揭還款一樣係俾銀行
    /// 嘅住屋開支，唔係信用卡還款轉賬）。信用卡還款唔中
    /// 呢度，照舊銀行→信用卡轉賬。
    private static func isRenovationLoanRepaymentWording(
        _ lower: String
    ) -> Bool {
        containsAny(lower, ["裝修貸款還款", "裝修貸款供款",
                            "裝修貸款月供", "renovation loan repayment"])
            && !containsAny(lower, ["信用卡", "credit card"])
    }

    /// Round27：裝修貸款批核／放款通知——貸款額唔係收入
    /// 亦唔係支出。有還款／供款扣賬字眼嗰陣唔算（嗰啲係
    /// 真還款，照入帳）。
    private static func isRenovationLoanApprovalNotice(
        _ lower: String
    ) -> Bool {
        containsAny(lower, ["裝修貸款", "renovation loan"])
            && containsAny(lower, ["已批核", "批核通知", "成功批核",
                                   "貸款批核", "已批出", "批出貸款",
                                   "已放款", "放款通知",
                                   "loan approved", "drawdown"])
            && !containsAny(lower, ["供款", "還款", "已扣賬", "已扣款",
                                    "已繳付", "付款成功", "repayment"])
    }

    /// Round28：香港退休收入用詞，唔開新分類：退休金／
    /// 長俸／年金派發同薪金一樣歸「薪金」（同津貼／生果金
    /// 慣例一致）。以前「退休金 HKD 15,000」冇方向詞變
    /// 轉賬＋待確認、「香港年金已入賬」跌做其他。裸「年金」
    /// 預設派發收入，年金保費喺開支表先判；裸「退休」唔入
    /// 表，退休雜誌／課程／儲蓄唔係收入。
    private static let retirementIncomeKeywords = [
        "退休金", "長俸", "公務員退休金", "每月退休金",
        "退休福利金", "退休收入",
        "年金派發", "年金收入", "每月年金", "香港年金",
        "退休年金派發", "年金",
        "高齡津貼", "長者生活津貼",
        "pension", "retirement pension", "annuity payout",
        "annuity payment", "monthly annuity"
    ]

    /// Round28：安老按揭／逆按揭每月派發係借貸提款，唔係
    /// 薪金式收入，歸「其他」收入；安老按揭利息／保費冇
    /// 月入字眼，照舊跟按揭歸家居水電（見 retirementKind
    /// 只認月入／派發複合詞）。
    private static let retirementOtherIncomeKeywords = [
        "安老按揭月入", "安老按揭年金", "安老按揭派發",
        "逆按揭月入", "保單逆按月入",
        "reverse mortgage payout"
    ]

    /// Round28：退休儲蓄開支用詞，歸「其他」（同強積金
    /// 供款／稅務慣例一致）：可扣稅自願性供款裸簡寫、退休
    /// 儲蓄／公積金供款、年金／退休保險保費。以前年金保費
    /// 俾「保費」判做家居保險、自願性供款冇受託人名就
    /// 未知商戶待確認。
    private static let retirementExpenseKeywords = [
        "可扣稅自願性供款", "自願性供款", "tvc供款",
        "退休儲蓄供款", "退休儲蓄計劃供款", "退休金供款",
        "公積金供款", "職業退休計劃供款", "退休計劃供款",
        "年金保費", "香港年金保費", "退休年金保費",
        "年金供款", "退休保險保費", "退休保險",
        "annuity premium", "retirement insurance premium",
        "voluntary contribution"
    ]

    /// Round28：強積金提取／整合係資產搬移唔係收入／支出
    /// （同賣出投資本金先例）：提取入銀行當轉賬，唔好成筆
    /// 累算權益當收入；整合／轉移係受託人之間搬移。強積金
    /// 基金轉換唔入呢度，照舊轉賬＋待確認（Round15）。
    private static let retirementTransferKeywords = [
        "強積金提取", "強積金分期提取", "強積金一筆過提取",
        "提取強積金", "mpf提取", "公積金提取",
        "職業退休計劃提取", "退休金提取",
        "強積金整合", "整合強積金", "強積金轉移",
        "強積金個人帳戶整合", "個人帳戶整合",
        "mpf withdrawal", "mpf consolidation"
    ]

    /// Round28：退休歡送宴／禮物歸「社交」（同婚宴／滿月
    /// 酒慣例一致），唔俾酒樓商戶名判做餐飲。
    private static let retirementSocialKeywords = [
        "退休歡送宴", "退休宴", "退休歡送會", "退休禮物",
        "歡送宴", "farewell dinner"
    ]

    private static let retirementCategoryKeywords =
        retirementIncomeKeywords + retirementOtherIncomeKeywords
        + retirementExpenseKeywords + retirementTransferKeywords
        + retirementSocialKeywords

    /// Round28：退休訊息方向種類。退休金／年金派發係薪金
    /// 收入、安老按揭月入係其他收入、供款保費係其他支出、
    /// 提取整合係轉賬、歡送宴係社交支出。
    private enum RetirementKind {
        case income, otherIncome, expense, transfer, social
    }

    /// 判斷訊息係邊種退休交易，唔係退休訊息回 nil。
    /// 退休雜誌／書／課程係教育消費、退休儲蓄／退休基金
    /// 裸轉賬係自己戶口搬移、退休規劃顧問嘅「服務收入」
    /// 係自由工作收入，全部唔入呢度。商戶名優先：惠康買
    /// 退休禮物、誠品買退休書照跟商戶表（跟 Round18–27
    /// 慣例）；酒樓收歡送宴唔喺零售名單，照歸社交。
    /// 次序重要：提取（轉賬）贏退休金（收入）、供款保費
    /// （支出）贏退休金／香港年金（收入）。
    private static func retirementKind(
        in lower: String, merchantLower: String = ""
    ) -> RetirementKind? {
        if containsAny(lower, ["退休雜誌", "退休書", "退休課程",
                               "退休講座", "退休規劃課程",
                               "年金雜誌", "年金課程"]) {
            return nil
        }
        if containsAny(lower, ["退休儲蓄", "退休基金"]),
           !containsAny(lower, retirementExpenseKeywords) {
            return nil
        }
        if containsAny(lower, ["費收入", "服務收入", "工作收入"]),
           !containsAny(lower, retirementIncomeKeywords
                        + retirementOtherIncomeKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, retirementCategoryKeywords) {
            return nil
        }
        if containsAny(lower, retirementTransferKeywords) {
            return .transfer
        }
        if containsAny(lower, retirementExpenseKeywords) {
            return .expense
        }
        if containsAny(lower, retirementSocialKeywords) {
            return .social
        }
        if containsAny(lower, retirementOtherIncomeKeywords) {
            return .otherIncome
        }
        if containsAny(lower, retirementIncomeKeywords) {
            return .income
        }
        return nil
    }

    /// Round28：退休分類按性質分。次序跟 retirementKind：
    /// 提取供款保費（其他）贏退休金（薪金）、歡送宴
    /// （社交）贏酒樓餐飲、安老按揭月入（其他）贏按揭
    /// 家居。
    private static func retirementCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard let kind = retirementKind(
            in: lower, merchantLower: merchantLower) else { return nil }
        switch kind {
        case .income: return .salary
        case .otherIncome, .expense, .transfer: return .other
        case .social: return .social
        }
    }

    /// Round28：強積金提取／整合嘅來源／目的地。提取：
    /// 強積金戶口 → 銀行（公積金就公積金戶口 → 銀行）；
    /// 整合／轉移：強積金戶口 → 強積金戶口。唔係提取整合
    /// 回 nil，呼叫方用返原本推斷。
    private static func retirementTransferPair(
        in lower: String
    ) -> (source: String, destination: String)? {
        guard retirementKind(in: lower) == .transfer else { return nil }
        if containsAny(lower, ["整合", "轉移", "consolidation"]) {
            return ("強積金戶口", "強積金戶口")
        }
        let source = containsAny(lower, ["公積金", "職業退休"])
            ? "公積金戶口" : "強積金戶口"
        return (source, "銀行")
    }

    /// Round29：香港緊急基金存入用詞——存入／撥入緊急
    /// 基金、應急儲備、備用金係自己戶口之間搬移（同買入
    /// 投資／退休儲蓄裸轉賬先例），歸「其他」轉賬，唔係
    /// 支出。以前「緊急／應急」全 repo 零命中：「存入緊急
    /// 基金 HKD 5,000 已扣賬」當支出、「緊急基金 HKD 5,000」
    /// 變轉賬＋待確認兼未知商戶。裸基金名預設存入（儲錢
    /// 簡寫），提取複合詞喺 emergencyFundKind 先判。
    private static let emergencyFundDepositKeywords = [
        "存入緊急基金", "撥入緊急基金", "緊急基金存入",
        "存入應急基金", "撥入應急基金", "應急基金存入",
        "存入緊急儲備", "撥入緊急儲備", "緊急儲備存入",
        "存入應急儲備", "應急儲備存入",
        "存入應急錢", "撥入應急錢", "應急錢存入",
        "存入備用金", "撥入備用金", "備用金存入",
        "緊急基金儲蓄", "應急基金儲蓄", "緊急基金存款",
        "緊急基金供款", "每月緊急基金",
        "emergency fund deposit", "emergency fund contribution",
        "emergency savings deposit", "rainy day fund deposit",
        "deposit to emergency fund", "save to emergency fund"
    ]

    /// Round29：緊急基金提取／動用係資產搬移唔係收入
    /// （同強積金提取先例）：攞應急錢入銀行當轉賬，之後
    /// 真使錢（醫療／維修）嗰筆先係支出，唔好雙重計算。
    private static let emergencyFundWithdrawalKeywords = [
        "提取緊急基金", "緊急基金提取", "動用緊急基金",
        "緊急基金動用", "提取應急基金", "應急基金提取",
        "動用應急基金", "提取緊急儲備", "緊急儲備提取",
        "動用緊急儲備", "提取應急儲備", "應急儲備提取",
        "提取應急錢", "動用應急錢", "攞應急錢", "拎應急錢",
        "提取備用金", "備用金提取", "動用備用金",
        "emergency fund withdrawal", "withdraw emergency fund",
        "rainy day fund withdrawal", "emergency savings withdrawal"
    ]

    /// Round29：緊急基金裸名（儲蓄目標種子名「緊急儲備」
    /// 同義）。裸名冇方向詞預設存入轉賬；利息／援助／
    /// 捐款／提取複合詞喺 emergencyFundKind 先判，唔俾
    /// 裸名搶走。裸「緊急」唔入表：緊急維修／醫療／機票
    /// 係按性質分嘅真支出。
    private static let emergencyFundNameKeywords = [
        "緊急基金", "應急基金", "緊急儲備", "應急儲備",
        "緊急備用金", "應急錢", "備用金",
        "emergency fund", "emergency savings", "rainy day fund"
    ]

    /// Round29：緊急援助金／救濟金係政府／關愛基金俾嘅
    /// 收入，同津貼一樣歸「薪金」。以前「緊急援助金已
    /// 入賬」跌做其他、簡寫變轉賬待確認。
    private static let emergencyAidKeywords = [
        "緊急援助金", "緊急救濟金", "緊急生活援助金",
        "緊急援助", "災後援助金", "關愛基金援助金",
        "emergency relief payment", "emergency assistance payment",
        "emergency aid payment"
    ]

    /// Round29：緊急基金利息同存款利息一樣歸「其他」
    /// 收入（Round24 慣例），唔俾裸基金名判做存入轉賬。
    private static let emergencyFundInterestKeywords = [
        "緊急基金利息", "應急基金利息", "緊急儲備利息",
        "應急儲備利息", "備用金利息", "應急錢利息",
        "emergency fund interest", "rainy day fund interest"
    ]

    /// Round29：捐款俾緊急／援助基金係俾外人嘅錢，歸
    /// 「雜費」（同慈善捐款種子慣例），唔係自己存錢轉賬。
    private static let emergencyDonationKeywords = [
        "緊急基金捐款", "應急基金捐款", "緊急援助捐款",
        "捐款緊急基金", "捐俾緊急基金", "捐款應急基金",
        "捐俾緊急援助", "緊急基金月捐",
        "emergency fund donation", "donate to emergency fund"
    ]

    private static let emergencyFundCategoryKeywords =
        emergencyFundDepositKeywords + emergencyFundWithdrawalKeywords
        + emergencyFundNameKeywords + emergencyAidKeywords
        + emergencyFundInterestKeywords + emergencyDonationKeywords

    /// Round29：緊急基金訊息方向種類。存入／提取係轉賬
    /// 其他、援助金係薪金收入、利息係其他收入、捐款係
    /// 雜費支出。
    private enum EmergencyFundKind {
        case transferIn, transferOut, aidIncome, interestIncome, donation
    }

    /// 判斷訊息係邊種緊急基金交易，唔係回 nil。緊急
    /// 維修／醫療／手術／機票／開鎖等真支出、緊急基金
    /// 課程／書／講座、顧問服務收入全部唔入呢度。商戶名
    /// 優先：惠康買應急錢包、誠品買緊急基金書照跟商戶表
    /// （跟 Round18–28 慣例）。次序重要：捐款／利息／
    /// 援助／提取贏裸基金名（存入）。
    private static func emergencyFundKind(
        in lower: String, merchantLower: String = ""
    ) -> EmergencyFundKind? {
        if containsAny(lower, ["緊急基金課程", "緊急基金講座",
                               "緊急基金雜誌", "緊急基金書",
                               "應急基金課程", "理財課程",
                               "應急錢包", "緊急錢包",
                               "emergency fund course"]) {
            return nil
        }
        if containsAny(lower, ["費收入", "服務收入", "工作收入"]),
           !containsAny(lower, emergencyAidKeywords
                        + emergencyFundInterestKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, emergencyFundCategoryKeywords) {
            return nil
        }
        if containsAny(lower, emergencyDonationKeywords)
            || (containsAny(lower, ["捐款", "捐俾", "月捐", "donation", "donate"])
                && containsAny(lower, emergencyFundNameKeywords
                               + emergencyAidKeywords)) {
            return .donation
        }
        if containsAny(lower, emergencyFundInterestKeywords) {
            return .interestIncome
        }
        if containsAny(lower, emergencyAidKeywords) {
            return .aidIncome
        }
        if containsAny(lower, emergencyFundWithdrawalKeywords) {
            return .transferOut
        }
        if containsAny(lower, emergencyFundDepositKeywords
                       + emergencyFundNameKeywords) {
            return .transferIn
        }
        return nil
    }

    /// Round29：緊急基金分類按性質分。次序跟
    /// emergencyFundKind：捐款雜費、援助金薪金、其餘其他。
    private static func emergencyFundCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard let kind = emergencyFundKind(
            in: lower, merchantLower: merchantLower) else { return nil }
        switch kind {
        case .aidIncome: return .salary
        case .donation: return .misc
        case .transferIn, .transferOut, .interestIncome: return .other
        }
    }

    /// Round29：緊急基金存入／提取嘅來源／目的地。存入：
    /// 銀行 → 緊急基金；提取：緊急基金 → 銀行（應急錢／
    /// 備用金一律正規化做「緊急基金」戶口）。唔係存入
    /// 提取回 nil，呼叫方用返原本推斷。
    private static func emergencyFundTransferPair(
        in lower: String
    ) -> (source: String, destination: String)? {
        switch emergencyFundKind(in: lower) {
        case .transferIn: return ("銀行", "緊急基金")
        case .transferOut: return ("緊急基金", "銀行")
        default: return nil
        }
    }


    /// Round30：香港還卡數口語（還卡數／找卡數／繳付卡數）
    /// 同信用卡還款一樣係銀行→信用卡轉賬，歸「其他」。
    /// 以前「還卡數」冇「還款」兩個字，唔算強轉賬字眼，
    /// 簡寫變轉賬＋待確認兼未知商戶。唔用裸「卡數」：
    /// 簽賬訊息順帶提卡數結欠唔可以變還卡數轉賬，裸
    /// 簡寫靠商戶抽取＋方向唔肯定待確認處理。
    private static let debtCardRepaymentKeywords = [
        "還卡數", "找卡數", "繳付卡數", "清還卡數", "卡數還款",
        "繳卡數", "還信用卡", "信用卡還款", "信用卡找數",
        "信用卡繳款", "繳付信用卡", "清還信用卡",
        "信用卡全數還款", "信用卡部分還款",
        "credit card repayment", "card repayment"
    ]

    /// Round30：私人／個人／稅務／學生貸款、財務公司、
    /// 分期付款供款係俾銀行／財務公司嘅支出，唔開新
    /// 分類歸「其他」（學生貸款跟 Round20 歸教育）。
    /// 以前「私人貸款還款」俾「還款」判做信用卡轉賬、
    /// 「分期付款」簡寫變轉賬待確認。裸「貸款」唔入表：
    /// 貸款額／批核金額唔係供款。按揭／裝修貸款／車貸
    /// 喺 debtKind 排除，照舊家居／交通。
    private static let debtLoanRepaymentKeywords = [
        "私人貸款還款", "私人貸款供款", "私人貸款月供",
        // Overnight round49：「私人貸款每月還款」夾住每月
        // 唔中連寫詞，以前跌做信用卡還款轉賬＋待確認，
        // 供款支出統計見唔到、信用卡欠款無端端減。
        "私人貸款每月還款", "私人貸款每月供款",
        "個人貸款每月還款", "稅務貸款每月還款",
        "貸款每月還款", "貸款每月供款", "每月貸款還款",
        "個人貸款還款", "個人貸款供款", "個人貸款月供",
        "稅務貸款還款", "稅務貸款供款", "稅務貸款月供",
        "學生貸款還款", "學生貸款供款", "學貸還款", "學貸供款",
        "財務公司還款", "財務公司供款",
        "結餘轉戶還款", "結餘轉戶供款",
        "循環貸款還款", "借貸還款", "貸款還款", "貸款供款",
        "貸款月供", "債務償還", "債務還款", "清還債務", "還債",
        "分期付款", "分期供款", "分期還款", "信用卡分期",
        "免息分期", "分期月供",
        "personal loan repayment", "loan repayment",
        "student loan repayment", "debt repayment",
        "installment payment", "instalment payment",
        "installment repayment", "instalment repayment"
    ]

    /// Round30：財務費用／循環利息／現金透支／遲繳費係
    /// 借貸成本支出，歸「其他」。以前「循環利息」俾裸
    /// 「利息」判做收入、「遲繳費」跌做其他待確認。
    /// 唔用裸「利息／罰息」：存款利息係收入、按揭罰息
    /// 係家居（Round23），只認明確複合詞。
    private static let debtFeeKeywords = [
        "財務費用", "循環利息", "現金透支利息", "現金透支手續費",
        "透支利息", "透支費用", "遲繳費", "遲繳費用",
        "逾期還款費", "逾期費用", "信用卡罰息",
        "私人貸款利息", "貸款利息", "分期手續費", "分期利息",
        "結餘轉戶手續費", "提前還款手續費", "提前清還手續費",
        "還款手續費", "債務重組費用", "卡數利息",
        "finance charge", "late payment fee", "late fee",
        "cash advance fee", "cash advance interest",
        "overdraft interest", "loan interest"
    ]

    /// Round30：結餘轉戶／債務重組係新貸款直接清舊卡數，
    /// 資產搬移當轉賬（銀行→信用卡），唔係支出亦唔係
    /// 收入；之後每月供款嗰筆先係支出（結餘轉戶還款
    /// 喺上面貸款表先判）。手續費喺費用表先判。
    private static let debtBalanceTransferKeywords = [
        "結餘轉戶", "結餘轉移", "債務重組",
        "balance transfer", "debt consolidation"
    ]

    /// Round30：朋友還錢／收到還款／還款回贈係收入，
    /// 歸「其他」（跟按揭回贈唔同，唔係家居）。以前
    /// 「朋友還錢已入賬」冇收入字眼變轉賬待確認。
    private static let debtIncomeKeywords = [
        "朋友還錢", "收到還款", "還款回贈", "貸款回贈",
        "債務豁免", "repayment cashback", "loan cashback",
        // Round60 sweep：貸款利息／分期付款／財務費
        // 用回贈係銀行俾返嘅錢，收入字眼要認得複合
        // 詞，唔俾利息／付款支出字眼搶走。
        "貸款利息回贈", "分期付款回贈", "分期供款回贈",
        "財務費用回贈", "循環利息回贈", "遲繳費回贈"
    ]

    private static let debtCategoryKeywords =
        debtCardRepaymentKeywords + debtLoanRepaymentKeywords
        + debtFeeKeywords + debtBalanceTransferKeywords
        + debtIncomeKeywords

    /// Round30：債務訊息方向種類。還卡數／結餘轉戶係
    /// 轉賬、貸款供款／財務費用係支出、朋友還錢係收入，
    /// 全部歸「其他」（學生貸款還款歸教育）。
    private enum DebtKind {
        case cardTransfer, balanceTransfer, loanExpense, feeExpense, income
    }

    /// 判斷訊息係邊種債務交易，唔係回 nil。按揭／裝修
    /// 貸款／車貸／強積金分期照舊跟返各自輪次（家居／
    /// 交通／轉賬），唔入呢度；貸款課程／債務書／顧問
    /// 服務收入全部唔入。商戶名優先：惠康買嘢順便提
    /// 卡數、誠品買債務書照跟商戶表（跟 Round18–29
    /// 慣例）。次序重要：費用／收入／貸款供款贏結餘
    /// 轉戶同裸卡數（結餘轉戶還款係支出、卡數利息係
    /// 費用、信用卡還款回贈係收入）。
    private static func debtKind(
        in lower: String, merchantLower: String = ""
    ) -> DebtKind? {
        if containsAny(lower, ["貸款課程", "債務課程", "還款課程",
                               "理財課程", "貸款講座", "債務書",
                               "還款書", "loan course"]) {
            return nil
        }
        if containsAny(lower, ["費收入", "服務收入", "工作收入"]),
           !containsAny(lower, debtIncomeKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, debtCategoryKeywords) {
            return nil
        }
        // 按揭／裝修貸款／車貸／強積金唔入呢度，除非訊息
        // 明講還卡數／結餘轉戶（嗰筆係卡數轉賬，唔俾順帶
        // 提嘅按揭字眼拗走）。
        if containsAny(lower, ["按揭", "樓按", "供樓", "裝修貸款",
                               "車貸", "汽車貸款", "供車", "汽車分期",
                               "強積金", "安老按揭", "mortgage"]),
           !containsAny(lower, debtCardRepaymentKeywords
                        + debtBalanceTransferKeywords) {
            return nil
        }
        // Round60 sweep：貸款利息／分期付款／財務費
        // 用回贈退款退回係銀行俾返嘅錢，收入歸其他，
        // 唔俾費用／供款支出搶走（跟信用卡年費回贈
        // 一致）；明講已付款／已扣賬賺回贈嗰陣金額
        // 係俾出去嗰筆，照舊費用／供款。
        let paidEarningCashback = lower.contains("回贈")
            && containsAny(lower, ["已付款", "付款成功",
                                   "已扣賬", "已扣款",
                                   "扣賬", "扣款"])
            && !containsAny(lower, ["已入賬", "已入帳",
                                    "退款", "退回",
                                    "credited"])
        if containsAny(lower, ["回贈", "退款", "退回",
                               "refund"]),
           !paidEarningCashback,
           containsAny(lower, debtFeeKeywords
               + debtLoanRepaymentKeywords) {
            return .income
        }
        if containsAny(lower, debtFeeKeywords) {
            return .feeExpense
        }
        if containsAny(lower, debtIncomeKeywords) {
            return .income
        }
        if containsAny(lower, debtLoanRepaymentKeywords) {
            return .loanExpense
        }
        if containsAny(lower, debtBalanceTransferKeywords) {
            return .balanceTransfer
        }
        if containsAny(lower, debtCardRepaymentKeywords) {
            return .cardTransfer
        }
        return nil
    }

    /// Round30：債務分類按性質分。學生貸款還款歸教育
    /// （跟 Round20 學生貸款一致），其餘一律「其他」。
    private static func debtCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard debtKind(in: lower, merchantLower: merchantLower) != nil
        else { return nil }
        if containsAny(lower, ["學生貸款", "學貸", "student loan"]) {
            return .education
        }
        return .other
    }

    /// Round31：香港慈善機構名——公益金／紅十字會／樂施會／
    /// 宣明會／無國界醫生／救世軍／保良局／東華三院等月捐
    /// 商戶，歸「雜費」（跟種子慈善捐款／CSV 慣例，唔開新
    /// 分類）。以前全 repo 零命中：「公益金月捐 HKD 200
    /// 已扣賬」跌做其他＋未知商戶、「樂施會 HKD 300」變
    /// 轉賬待確認。醫院／學校同名機構（明愛醫院／保良局
    /// 幼稚園）喺 charityKind 按性質排除，照歸醫療／教育。
    private static let charityOrgKeywords = [
        "公益金", "香港紅十字會", "紅十字會", "樂施會",
        "世界宣明會", "宣明會", "無國界醫生", "救世軍",
        "保良局", "東華三院", "仁愛堂", "明愛", "奧比斯",
        "綠色和平", "世界自然基金會", "惜食堂", "食物銀行",
        "保護遺棄動物協會", "兒童癌病基金", "香港癌症基金會",
        "匡智會", "協康會", "香港盲人輔導會",
        "community chest", "red cross", "oxfam", "world vision",
        "doctors without borders", "salvation army",
        "po leung kuk", "tung wah", "yan oi tong", "caritas",
        "orbis", "greenpeace", "wwf", "food angel"
    ]

    /// Round31：捐款用詞——月捐／助養兒童／賣旗／賑災／
    /// 步行籌款／慈善晚宴義賣／可扣稅捐款係俾外人嘅雜費
    /// 支出。以前「慈善捐款 HKD 500 轉賬成功」俾判自己
    /// 戶口轉賬、「助養兒童」跌做其他。裸「籌款」唔入表：
    /// 籌到定捐出唔肯定，只認明確複合詞；捐血／器官捐贈／
    /// 物資捐贈唔係錢，喺 charityKind 排除。
    private static let charityDonationWordingKeywords = [
        "慈善捐款", "可扣稅捐款", "一次性捐款", "定期捐款",
        "自動轉賬捐款", "信用卡捐款", "賑災捐款", "賣旗捐款",
        "義賣捐款", "慈善基金捐款", "月捐", "捐款", "捐俾",
        "捐贈", "善款", "賑災", "助養兒童", "助養", "賣旗",
        "慈善籌款", "步行籌款", "慈善步行", "慈善跑",
        "慈善晚宴", "慈善義賣", "義賣", "慈善",
        "charity donation", "monthly donation", "donation",
        "donate", "child sponsorship", "sponsor a child",
        "flag day", "charity walk", "charity gala",
        "charity sale", "fundraising donation",
        "tax-deductible donation"
    ]

    private static let charityExpenseKeywords =
        charityDonationWordingKeywords + charityOrgKeywords

    /// Round31：收到捐款／籌款收入／遺贈係收入，歸「雜費」
    /// （跟捐款支出同分類，退款一樣）。以前「收到捐款已
    /// 入賬」跌做其他。
    private static let charityIncomeKeywords = [
        "收到捐款", "捐款收入", "善款收入", "籌款收入",
        "收到善款", "慈善收入", "遺贈收入", "收到遺贈",
        "donation income", "donations received",
        "fundraising income"
    ]

    private static let charityCategoryKeywords =
        charityExpenseKeywords + charityIncomeKeywords

    /// Round31：慈善訊息方向種類。捐款支出／收到捐款收入
    /// 一律歸「雜費」。
    private enum CharityKind {
        case expense, income
    }

    /// 判斷訊息係邊種慈善交易，唔係回 nil。機構醫院／
    /// 學校／安老院／二手店按性質分（醫療／教育／購物），
    /// 有明確捐款字眼先入呢度；捐血／器官／物資、帛金
    /// （社交）、緊急基金捐款（Round29）、信用卡還款、
    /// 慈善課程／顧問服務收入全部唔入。商戶名優先：惠康
    /// 買嘢順便提捐款、誠品買慈善書照跟商戶表（跟
    /// Round18–30 慣例）。次序重要：收入贏支出（收到
    /// 捐款含「捐款」）。
    private static func charityKind(
        in lower: String, merchantLower: String = ""
    ) -> CharityKind? {
        if containsAny(lower, ["慈善課程", "捐款課程", "籌款課程",
                               "慈善講座", "籌款講座", "慈善書",
                               "捐款書", "charity course",
                               "fundraising course"]) {
            return nil
        }
        if containsAny(lower, ["捐血", "捐髓", "器官捐贈",
                               "捐贈器官", "捐贈物資", "物資捐贈",
                               "舊衣回收", "捐贈舊衣", "帛金"]),
           !containsAny(lower, ["捐款", "月捐", "善款"]) {
            return nil
        }
        if containsAny(lower, emergencyFundNameKeywords
                       + emergencyDonationKeywords) {
            return nil
        }
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment"]) {
            return nil
        }
        if containsAny(lower, ["費收入", "服務收入", "工作收入"]),
           !containsAny(lower, charityIncomeKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, charityCategoryKeywords) {
            return nil
        }
        if containsAny(lower, ["醫院", "診所", "醫療費", "學費",
                               "幼稚園", "學校", "安老院", "護老院",
                               "長者中心", "二手店", "商店", "獸醫"]),
           !containsAny(lower, charityDonationWordingKeywords) {
            return nil
        }
        if containsAny(lower, charityIncomeKeywords) {
            return .income
        }
        if containsAny(lower, charityExpenseKeywords) {
            return .expense
        }
        return nil
    }


    /// Round32：香港副業收入用詞（二手轉賣／Carousell 賣出／
    /// 代購團購／市集擺檔／手作寄賣／YouTube 廣告收益／直播
    /// 打賞／補習教琴／寵物托管放狗／出租相機器材），同兼職
    /// 自由工作收入一樣歸「薪金」，唔開新分類。以前全 repo
    /// 零命中：「副業收入 HKD 2,000」跌做其他＋未知商戶、
    /// 「補習收入」俾補習教育搶走、「YouTube 廣告收益」俾
    /// 訂閱搶走兼俾推廣判斷吞咗、「Carousell 賣出收入」俾
    /// 購物搶走。裸「代購／團購／市集／補習」唔入表——俾錢
    /// 代購／去市集買嘢／俾補習費嗰陣係支出，只認明確收入
    /// 複合詞；裸「副業」入表（簡寫多數係講收入，副業開支
    /// 複合詞喺 sideHustleKind 先判支出）。
    private static let sideHustleIncomeKeywords = [
        "副業收入", "副業",
        "二手轉賣收入", "轉賣收入", "轉售收入", "二手賣出收入",
        "二手收入", "賣出收入", "carousell收入", "旋轉拍賣收入",
        "代購收入", "團購收入", "市集收入", "擺檔收入",
        "手作收入", "手工藝收入", "寄賣收入",
        "廣告收益", "頻道收益", "youtube收益", "直播打賞",
        "補習收入", "教琴收入",
        "寵物托管收入", "寵物託管收入", "放狗收入",
        "出租相機收入", "出租器材收入", "ig shop收入",
        "side hustle income", "resale income",
        "youtube revenue", "ad revenue", "tutoring income"
    ]

    /// Round32：副業營運開支用詞（入貨成本／檔租攤位費／
    /// 寄賣佣金／平台手續費／順豐寄貨／手作材料），歸
    /// 「雜費」（同 Round21 營運開支一致）。以前「入貨成本
    /// HKD 3,000 轉賬成功」變轉賬待確認、「檔租」跌做其他。
    /// 裸「材料／順豐」唔入表：裝修材料歸購物、順豐到付
    /// 買嘢唔肯定，只認寄貨／速運複合詞。
    private static let sideHustleExpenseKeywords = [
        "副業開支", "副業支出", "副業成本",
        "入貨成本", "入貨費", "入貨",
        "檔租", "市集檔租", "市集租金", "攤位租金", "攤位費",
        "擺檔費", "寄賣佣金", "寄賣費", "平台手續費",
        "carousell手續費", "旋轉拍賣手續費",
        "順豐寄貨", "順豐速運", "寄貨運費",
        "代購成本", "團購成本", "產品攝影費",
        "手作材料", "手工材料"
    ]

    private static let sideHustleCategoryKeywords =
        sideHustleIncomeKeywords + sideHustleExpenseKeywords

    /// Round32：副業訊息方向種類。收入歸薪金、開支歸雜費。
    private enum SideHustleKind {
        case income, expense
    }

    /// 判斷訊息係邊種副業交易，唔係回 nil。慈善義賣
    /// （Round31 雜費）、賣出股票／基金（Round24 轉賬）、
    /// 副業課程／二手書（教育／購物）、信用卡還款全部唔入。
    /// 商戶名優先：惠康買手作材料、誠品買副業書照跟商戶表
    /// （跟 Round18–31 慣例）。次序重要：副業開支／入貨
    /// 成本複合詞贏裸「副業」收入詞（除非明講實收／已
    /// 入賬，嗰筆係扣成本後嘅收入）；其餘收入贏開支
    /// （副業收入明細順帶提入貨成本，成筆係收入）。
    private static func sideHustleKind(
        in lower: String, merchantLower: String = ""
    ) -> SideHustleKind? {
        if containsAny(lower, ["副業課程", "網店課程", "代購課程",
                               "副業書", "二手書", "慈善義賣",
                               "義賣", "賣出股票", "賣股票",
                               "賣出基金", "贖回基金",
                               "side hustle course"]) {
            return nil
        }
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment"]) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, sideHustleCategoryKeywords) {
            return nil
        }
        if containsAny(lower, ["副業開支", "副業支出", "副業成本",
                               "入貨成本", "代購成本", "團購成本"]),
           !containsAny(lower, ["實收", "已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsAny(lower, sideHustleIncomeKeywords) {
            return .income
        }
        if containsAny(lower, sideHustleExpenseKeywords) {
            return .expense
        }
        return nil
    }

    /// Round33：香港搬屋開支用詞（搬屋公司／搬運／迷你倉
    /// 倉租／租金按金兩按一上／地產佣金打釐印／水電煤轉名
    /// 開戶按金／寬頻搬遷／交吉退租清潔／棄置吊運傢俬／
    /// 搬屋紙箱包裝／搬屋保險），唔開新分類，一律歸「家居
    /// 水電」（同租金／管理費／地產佣金 Round23 一致）。
    /// 以前全 repo 零命中：「搬屋費 HKD 8,000 轉賬成功」
    /// 變轉賬待確認、「迷你倉租金」跌做其他、「租金按金」
    /// 冇商戶抽取。裸「清潔／安裝／紙箱」唔入表——家居
    /// 清潔已有表、冷氣安裝係裝修、買紙箱係購物，只認搬屋
    /// 複合詞；裸「按金／押金」入表（租屋簡寫多數係俾
    /// 按金，酒店／租車／託嬰按金喺 movingKind 排除）。
    /// 裸「存倉費」唔入表：嗰個係證券存倉費（Round24）。
    private static let movingExpenseKeywords = [
        "搬屋開支", "搬屋支出", "搬屋費用", "搬屋費",
        "搬屋公司", "搬屋服務", "搬屋",
        "搬遷開支", "搬遷費用", "搬遷費",
        "搬運費", "搬運公司", "搬運服務", "傢俬搬運", "搬傢俬",
        "迷你倉租金", "迷你倉租", "迷你倉",
        "租倉費", "租倉", "倉租", "臨時倉租金", "臨時倉",
        "租金按金", "租屋按金", "租約按金", "上期按金",
        "兩按一上", "兩按", "按金", "租屋押金", "押金",
        "地產佣金", "租約印花稅", "租約登記費", "租約費",
        "打釐印費", "打釐印",
        "水電煤轉名費", "水電煤轉名", "轉名費",
        "煤氣轉名", "電費轉名", "水費轉名",
        "開戶按金", "煤氣按金", "電費按金", "水費按金",
        "寬頻搬遷費", "寬頻搬遷", "搬遷安裝費", "寬頻安裝費",
        "交吉清潔", "退租清潔", "搬屋清潔", "清潔交吉",
        "交吉費", "棄置傢俬費", "棄置傢俬", "傢俬棄置",
        "清走傢俬", "棄置費", "吊運費", "吊運", "吊傢俬",
        "搬屋紙箱", "搬屋包裝", "搬屋保險", "搬運保險",
        "搬屋臨時住宿",
        "moving company", "moving service", "moving fee",
        "moving expense", "removal company", "removals",
        "mini storage", "storage rental", "rental deposit",
        "security deposit", "lease deposit",
        "estate agent commission"
    ]

    /// Round33：按金退回／收到租客按金係收入，跟返開支
    /// 分類「家居水電」（同入貨退款跟雜費慣例），唔當薪金。
    /// 以前「退租按金退回 HKD 28,000 已入賬」靠「退回」
    /// 判收入但分類跌做其他，仲可能俾「按金」支出表搶。
    private static let movingIncomeKeywords = [
        "退租按金退回", "按金退回", "退回按金", "按金退款",
        "退租按金", "業主退按金", "押金退回", "退回押金",
        "押金退款", "退租押金", "煤氣按金退回",
        "電費按金退回", "水費按金退回", "迷你倉按金退回",
        "倉租退款", "搬屋退款", "搬運退款",
        "收到租客按金", "租客按金", "收到按金", "收到押金",
        "deposit refund", "rental deposit refund",
        "security deposit refund", "deposit returned"
    ]

    private static let movingCategoryKeywords =
        movingExpenseKeywords + movingIncomeKeywords

    /// Round33：搬屋訊息方向種類。開支同按金退回都歸家居。
    private enum MovingKind {
        case income, expense
    }

    /// 判斷訊息係邊種搬屋交易，唔係回 nil。搬屋／搬遷津貼
    /// （薪金）、酒店／租車／託嬰／婚宴按金、信用卡還款
    /// 全部唔入。商戶名優先：惠康買搬屋紙箱、IKEA 買
    /// 紙箱照跟商戶表（跟 Round18–32 慣例）。次序重要：
    /// 按金退回複合詞贏裸「按金」支出詞；但明細明講實付／
    /// 已付款嘅搬屋費贏順帶提嘅按金退回（成筆係支出）。
    private static func movingKind(
        in lower: String, merchantLower: String = ""
    ) -> MovingKind? {
        if containsAny(lower, ["搬屋津貼", "搬遷津貼",
                               "酒店按金", "租車按金",
                               "託嬰按金", "婚宴按金",
                               "訂枱按金", "按金授權",
                               "relocation allowance"]) {
            return nil
        }
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment"]) {
            return nil
        }
        // 地產代理收到佣金入賬係代理收入，唔係租客俾佣金
        // （Round23 慣例）；有付款字眼先當搬屋開支。
        if containsAny(lower, ["地產佣金", "estate agent commission"]),
           containsAny(lower, ["已入賬", "已入帳", "收到",
                               "收款", "credited", "received"]),
           !containsAny(lower, ["已付款", "付款成功", "已扣賬",
                                "已扣款", "轉賬成功"]) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, movingCategoryKeywords) {
            return nil
        }
        if containsAny(lower, ["搬屋開支", "搬屋支出",
                               "搬屋費用", "搬屋費", "搬運費",
                               "迷你倉租金", "倉租",
                               "交吉清潔", "退租清潔"]),
           containsAny(lower, ["實付", "已付款", "已扣賬",
                               "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsAny(lower, movingIncomeKeywords) {
            return .income
        }
        if containsAny(lower, movingExpenseKeywords) {
            return .expense
        }
        return nil
    }


    /// Round34：香港移民開支用詞（移民外國：BN(O)／加拿大
    /// Stream／澳洲簽證費、醫療附加費 IHS、移民顧問律師、
    /// 移民體檢、良民證、公證翻譯；來港：高才通／優才／
    /// 專才／受養人簽證、永居居留權申請；證件：特區護照
    /// 續期換領、身份證補領換領、入境處收費），唔開新
    /// 分類，一律歸「雜費」（同捐款／入貨一致，係一次性
    /// 行政開支）。以前全 repo 零命中：「簽證費 HKD 15,000
    /// 轉賬成功」變轉賬待確認、「移民顧問費」俾「顧問費」
    /// 自由工作字眼搶做薪金、「移民體檢」跌做醫療、裸
    /// 「簽證費」冇商戶抽取。裸「體檢／翻譯／律師費」唔入
    /// 表——一般體檢係醫療、一般翻譯律師跟返各自分類，
    /// 只認移民複合詞；雅思／IELTS 照舊教育（Round20），
    /// 唔俾移民搶走；強積金永久離港提取照舊資產轉賬
    /// （Round28），唔入呢度。
    private static let immigrationExpenseKeywords = [
        "移民開支", "移民支出", "移民費用", "移民費",
        "移民顧問費", "移民顧問", "移民律師費", "移民律師",
        "移民申請費", "移民申請", "移民公司", "移民中介",
        "移民體檢費", "移民體檢", "移民保險",
        "英國移民", "加拿大移民", "澳洲移民", "澳大利亞移民",
        "美國移民", "投資移民申請", "投資移民",
        "簽證申請費", "簽證費", "簽證費用", "簽證申請",
        "工作簽證", "學生簽證", "配偶簽證", "受養人簽證",
        "探親簽證", "旅遊簽證", "電子簽證", "落地簽證",
        "簽證續期費", "簽證續期", "續簽費", "續簽",
        "bn(o)簽證", "bno簽證", "bn(o) visa", "bno visa",
        "醫療附加費", "immigration health surcharge",
        "高才通申請", "高才通", "優才計劃", "專才計劃",
        "受養人申請", "永居申請", "居留權申請",
        "入境處收費", "入境處費用", "入境事務處收費",
        "護照續期費", "護照續期", "護照換領", "護照申請費",
        "特區護照費", "特區護照", "護照費", "護照",
        "身份證換領", "身份證補領", "補領身份證",
        "換領身份證", "身份證費",
        "良民證", "無犯罪紀錄證明", "無犯罪證明",
        "公證費", "文件公證", "公證翻譯", "翻譯公證",
        "移民文件翻譯", "學歷認證費", "學歷認證",
        "visa fee", "visa application", "work visa",
        "student visa", "spouse visa", "dependant visa",
        "dependent visa", "tourist visa", "evisa", "e-visa",
        "immigration consultant", "immigration lawyer",
        "immigration fee", "immigration application",
        "passport renewal", "passport fee",
        "police clearance", "notary fee", "notarisation",
        "notarization",
        "移民", "簽證"
    ]

    /// Round34：簽證費／醫療附加費退款係收入，跟返開支
    /// 分類「雜費」（同按金退回跟家居慣例），唔當薪金。
    /// 以前「簽證費退款 HKD 15,000 已入賬」靠「退款」判
    /// 收入但分類跌做其他，仲可能俾「簽證費」支出表搶。
    private static let immigrationIncomeKeywords = [
        "簽證費退款", "簽證退款", "退回簽證費",
        "醫療附加費退款", "移民費退款", "移民退款",
        // Round35 compile sweep 修 Round34：顧問／律師／
        // 申請費退款以前唔喺收入表，裸標題俾「移民顧問
        // 費」支出詞判做已知消費商戶。
        "移民顧問費退款", "移民律師費退款",
        "移民申請費退款",
        "護照費退款", "申請費退回",
        "visa fee refund", "visa refund",
        "immigration health surcharge refund", "ihs refund"
    ]

    private static let immigrationCategoryKeywords =
        immigrationExpenseKeywords + immigrationIncomeKeywords

    /// Round34：移民訊息方向種類。開支同退款都歸雜費。
    private enum ImmigrationKind {
        case income, expense
    }

    /// 判斷訊息係邊種移民交易，唔係回 nil。移民／簽證
    /// 津貼（薪金）、雅思語言試（教育）、強積金提取
    /// （資產轉賬）、移民顧問自己收費收入（供應商收入）、
    /// 信用卡還款全部唔入。商戶名優先：惠康買護照套、
    /// 誠品買移民書照跟商戶表（跟 Round18–33 慣例）。
    /// 次序重要：退款複合詞贏裸「簽證費」支出詞；但明細
    /// 明講實付／已付款嘅簽證費贏順帶提嘅退款（成筆係
    /// 支出）。
    private static func immigrationKind(
        in lower: String, merchantLower: String = ""
    ) -> ImmigrationKind? {
        if containsAny(lower, ["移民津貼", "簽證津貼",
                               "relocation allowance",
                               "強積金", "公積金",
                               "雅思", "ielts", "托福", "toefl"]) {
            return nil
        }
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment"]) {
            return nil
        }
        // 移民顧問／律師收到客戶錢入賬係供應商收入，唔係
        // 自己俾移民費；有付款字眼先當移民開支。
        // GH354：退款入賬唔係供應商收入——以前「移民顧問
        // 費退款 HKD … 已入賬」俾呢度排除做 nil，冇移民
        // 方向覆寫，初始方向打和跌做轉賬（run354 Round34
        // 紅）。跟護老 GH336 一致，退款寫法留返下面
        // immigrationIncomeKeywords 判收入。
        if containsAny(lower, ["移民顧問費", "移民律師費",
                               "移民顧問", "移民律師"]),
           containsAny(lower, ["已入賬", "已入帳", "收到",
                               "收款", "收入", "credited",
                               "received"]),
           !containsAny(lower, ["已付款", "付款成功", "已扣賬",
                                "已扣款", "轉賬成功"]),
           !containsAny(lower, ["退款", "退回", "refund"]) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, immigrationCategoryKeywords) {
            return nil
        }
        if containsAny(lower, ["移民開支", "移民支出",
                               "移民費用", "移民費", "簽證費",
                               "移民顧問費", "護照續期"]),
           containsAny(lower, ["實付", "已付款", "已扣賬",
                               "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsAny(lower, immigrationIncomeKeywords) {
            return .income
        }
        if containsAny(lower, immigrationExpenseKeywords) {
            return .expense
        }
        return nil
    }

    /// Round35：香港護老／長期護理開支用詞（院舍月費／
    /// 按金／宿位／院舍券、社區照顧服務券自付額、日間
    /// 照顧／暫託／喘息、護老者支援、居家安老／長期
    /// 護理、認知障礙／腦退化訓練、輔具租借／護理床／
    /// 氧氣機、樂齡家居改裝／扶手安裝），唔開新分類，
    /// 一律歸「醫療」（跟 Round19 護老院／陪診／平安鐘
    /// 一致，係父母長期照顧開支）。以前全 repo 零命中：
    /// 「院舍按金」俾裸「按金」搬屋表搶做家居、「東華
    /// 三院院舍月費」俾機構名搶做慈善雜費、「社區照顧
    /// 券自付額／長者暫託」跌做其他＋未知商戶。裸「照顧
    /// ／暫託幼兒／日間照顧兒童」唔入／排除——育兒託管
    /// 歸教育；照顧者／護老者津貼照舊薪金、捐款俾院舍
    /// 照舊慈善雜費、外傭照顧長者照舊家居、樂悠咭照舊
    /// 交通，全部喺 elderlyCareKind 排除。
    private static let elderlyCareExpenseKeywords = [
        "護老開支", "護老支出", "護老費用", "護老費",
        "長者照顧開支", "長者照顧支出", "長者照顧費用",
        "長者照顧費", "長者照顧服務", "長者照顧",
        "院舍月費", "院舍費用", "院舍費", "院舍按金",
        "院舍宿位費", "院舍宿位", "院舍券", "長者院舍",
        "護養院", "安老宿位", "長者宿位", "宿位費",
        "安老服務費", "安老服務", "長者服務費",
        "社區照顧服務券", "社區照顧券", "社區照顧服務",
        "社區照顧", "長者社區照顧", "改善家居及社區照顧",
        "綜合家居照顧", "日間照顧中心", "長者日間照顧",
        "日間照顧服務",
        "長者地區中心", "長者鄰舍中心",
        "暫託宿位", "長者暫託", "暫託服務費", "暫託服務",
        "暫託費", "喘息服務",
        "護老者支援", "照顧者支援服務", "照顧者支援",
        "居家安老", "長期護理保險", "長期護理",
        "認知障礙症", "認知障礙", "腦退化症", "腦退化",
        "記憶門診", "認知訓練", "柏金遜症", "柏金遜",
        "吞嚥治療", "護送服務",
        "輔具租借", "輔具租賃", "輪椅租借", "護理床",
        "醫療床", "氧氣機", "呼吸機", "抽痰機",
        "浴椅", "便椅", "防褥瘡床褥", "防褥瘡",
        "造口用品", "鼻胃管",
        "樂齡家居改裝", "長者家居改裝", "樂齡改裝",
        "扶手安裝", "長者扶手",
        "residential care home", "residential care",
        "elderly home", "care home fee", "care home",
        "respite care", "day care centre for elderly",
        "elderly day care", "community care voucher",
        "community care service", "home care service",
        "long-term care", "long term care",
        "dementia care", "nursing bed",
        "oxygen concentrator",
        "院舍", "護老"
    ]

    /// Round35：院舍按金退回／院舍費退款係收入，跟返
    /// 開支分類「醫療」（同按金退回跟家居慣例），唔當
    /// 薪金。以前「院舍按金退回 HKD 20,000 已入賬」俾
    /// 裸「按金退回」搬屋表搶做家居收入。
    private static let elderlyCareIncomeKeywords = [
        "院舍按金退回", "退回院舍按金", "院舍按金退款",
        "院舍月費退款", "院舍費退款", "院舍退款",
        "暫託費退款", "暫託服務退款", "社區照顧券退款",
        "護老費退款", "長者照顧費退款",
        // GH336：護老院／安老院／老人院退款同院舍費
        // 退款一樣係錢返嚟，跟返醫療，唔係供應商收入。
        "護老院退款", "安老院退款", "老人院退款",
        "護老退款",
        "care home deposit refund", "residential care refund",
        "respite care refund"
    ]

    private static let elderlyCareCategoryKeywords =
        elderlyCareExpenseKeywords + elderlyCareIncomeKeywords

    /// Round35：護老訊息方向種類。開支同退款都歸醫療。
    private enum ElderlyCareKind {
        case income, expense
    }

    /// 判斷訊息係邊種護老交易，唔係回 nil。照顧者／
    /// 護老者津貼（薪金）、捐款俾院舍（慈善雜費）、
    /// 外傭／家傭照顧長者（家居）、樂悠咭／復康巴士
    /// （交通）、安老按揭（Round28 其他）、暫託幼兒
    /// （教育）、寵物、信用卡還款全部唔入。商戶名
    /// 優先：惠康買護理床、IKEA 買扶手照跟商戶表
    /// （跟 Round18–34 慣例）。次序重要：明細明講實付
    /// ／自付額嘅院舍費贏順帶提嘅津貼（成筆係支出）；
    /// 退款複合詞贏裸「院舍」支出詞；院舍收到月費入賬
    /// 係供應商收入，唔係自己俾護老費。
    private static func elderlyCareKind(
        in lower: String, merchantLower: String = ""
    ) -> ElderlyCareKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "外傭", "家傭", "工人姐姐",
                               "菲傭", "印傭", "泰傭", "僱傭中心",
                               "鐘點工",
                               "樂悠咭", "joyyou", "長者乘車",
                               "兩蚊乘車", "復康巴士",
                               "安老按揭", "寵物", "獸醫",
                               "暫託幼兒", "幼兒暫託",
                               "日間照顧兒童", "兒童日間照顧"]) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, elderlyCareCategoryKeywords) {
            return nil
        }
        // Round36 compile sweep 修 Round35：實付先判只認
        // 明確費用複合詞，唔認裸「護老／院舍」——以前
        // 「護老者津貼已付款／院舍津貼已付款」俾裸詞＋
        // 已付款搶做醫療支出，津貼排除排喺後面冇機會；
        // 院舍按金退回／院舍費退款明講已付款（銀行俾返
        // 退款）亦唔可以搶做支出，退款複合詞要贏。
        if containsAny(lower, ["院舍月費", "院舍費用", "院舍費",
                               "院舍按金", "社區照顧服務券",
                               "社區照顧券", "暫託費",
                               "護老開支", "長者照顧費",
                               "長者照顧開支"]),
           containsAny(lower, ["實付", "自付額", "已付款",
                               "付款成功", "已扣賬", "已扣款"]),
           !containsAny(lower, elderlyCareIncomeKeywords),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsAny(lower, ["津貼", "allowance"]) {
            return nil
        }
        if containsAny(lower, elderlyCareIncomeKeywords) {
            return .income
        }
        // 院舍／護理機構收到月費入賬係供應商收入，唔係
        // 自己俾護老費；有付款字眼先當護老開支。
        // GH336：退款入賬唔係供應商收入——以前「護老院
        // 退款 HKD 1,000 已入賬」俾呢度排除做 nil，冇
        // 護老方向覆寫，初始方向打和＋已知消費商戶判
        // 支出，退款變支出。退款複合詞上面已判收入，
        // 其餘退款寫法留返下面判開支種類，parse 退款
        // 覆寫再拗返收入。
        if containsAny(lower, elderlyCareExpenseKeywords),
           containsAny(lower, ["已入賬", "已入帳", "收到",
                               "收款", "收入", "credited",
                               "received"]),
           !containsAny(lower, ["已付款", "付款成功", "已扣賬",
                                "已扣款", "轉賬成功"]),
           !containsAny(lower, ["退款", "退回", "refund"]) {
            return nil
        }
        if containsAny(lower, elderlyCareExpenseKeywords) {
            return .expense
        }
        return nil
    }

    /// Round36：香港外籍家庭傭工開支用詞（外傭／家傭／
    /// 工人姐姐月薪人工、膳食伙食津貼、僱傭中心中介費、
    /// 外傭保險、簽證費、回鄉來港機票、驗身醫療費、合約
    /// 認證公證、長期服務金遣散費代通知金年假補償、利是
    /// 花紅、僱員再培訓徵款、鐘點工），唔開新分類，一律
    /// 歸「家居水電」（跟既有外傭／家傭／工人姐姐家居
    /// 一致，係請姐姐嘅成套成本）。以前得裸「外傭／家傭／
    /// 外傭中介費」：外傭月薪／膳食津貼／長期服務金俾
    /// 薪金表搶做自己收入、外傭簽證費俾移民表搶做雜費、
    /// 菲傭／印傭／僱傭中心／外傭保險機票驗身跌做其他
    /// ＋未知商戶。裸「月薪／膳食津貼／長期服務金／簽證
    /// 費／中介費／姐姐」唔入表——自己份糧、自己簽證費、
    /// 地產中介、親姊妹都唔係外傭開支，只認外傭複合詞
    /// 同明確傭工稱呼；捐款／陪月／照顧者津貼／外傭津貼
    /// （收到嘅資助）喺 domesticHelperKind 排除。
    private static let domesticHelperExpenseKeywords = [
        "外傭開支", "外傭支出", "外傭費用", "外傭費",
        "家傭開支", "家傭支出", "家傭費用", "家傭費",
        "工人姐姐開支", "工人姐姐費用",
        "外傭月薪", "外傭薪金", "外傭工資", "外傭人工",
        "外傭糧", "家傭月薪", "家傭薪金", "家傭人工",
        "工人姐姐月薪", "姐姐月薪", "姐姐薪金",
        "姐姐人工", "傭工月薪", "傭工薪金", "傭工人工",
        "外傭膳食津貼", "家傭膳食津貼",
        "外傭伙食津貼", "家傭伙食津貼",
        "工人姐姐膳食", "外傭膳食費", "家傭膳食費",
        "外傭中介費", "家傭中介費", "傭工中介費",
        "工人姐姐中介費", "外傭中介", "家傭中介",
        "僱傭中心", "外傭續約費", "外傭續約",
        "外傭保險", "家傭保險", "傭工保險",
        "工人姐姐保險", "外傭保費", "家傭保費",
        "外傭簽證費", "家傭簽證費", "傭工簽證費",
        "外傭工作簽證", "外傭簽證", "家傭簽證",
        "傭工簽證", "工人姐姐簽證",
        "外傭機票", "家傭機票", "工人姐姐機票",
        "姐姐機票", "外傭回鄉機票", "外傭來港機票",
        "外傭返鄉機票", "傭工機票",
        "外傭驗身費", "外傭驗身", "家傭驗身",
        "姐姐驗身費", "外傭醫療費", "家傭醫療費",
        "外傭身體檢查", "外傭醫療檢查", "外傭疫苗費",
        "外傭合約認證", "外傭合約公證",
        "家傭合約認證", "領事館合約認證",
        "外傭長期服務金", "家傭長期服務金",
        "姐姐長期服務金", "傭工長期服務金",
        "外傭遣散費", "家傭遣散費",
        "外傭代通知金", "家傭代通知金",
        "外傭年假補償", "家傭年假補償",
        "外傭假期補償", "姐姐假期補償",
        "外傭休息日補償", "外傭法定假日補償",
        "外傭利是", "家傭利是", "姐姐利是",
        "外傭花紅", "姐姐花紅", "外傭獎金",
        "僱員再培訓徵款", "外傭徵款", "僱傭徵款",
        "外傭按金", "家傭按金",
        "外傭住宿費", "外傭交通費", "外傭培訓費",
        "鐘點工", "鐘點傭工", "鐘點家傭", "鐘點清潔",
        "domestic helper salary", "domestic helper wage",
        "domestic helper insurance", "domestic helper agency",
        "foreign domestic helper", "domestic helper",
        "helper salary", "helper wage", "helper insurance",
        "helper visa", "helper agency",
        "maid salary", "maid agency", "maid insurance",
        "外籍家庭傭工", "家庭傭工",
        "工人姐姐", "菲傭", "印傭", "泰傭", "緬傭",
        "傭工", "家傭", "外傭"
    ]

    /// Round36：外傭中介費／保險／機票／簽證費退款同
    /// 保險賠償係收入，跟返開支分類「家居水電」（同按金
    /// 退回跟家居慣例），唔當薪金。以前「外傭中介費退款
    /// HKD 5,000 已入賬」靠「退款」判收入但分類俾裸
    /// 「外傭」啱啱好歸家居，機票退款就跌去交通／其他。
    private static let domesticHelperIncomeKeywords = [
        "外傭中介費退款", "家傭中介費退款",
        "僱傭中心退款", "外傭中介退款",
        "外傭保險退款", "家傭保險退款",
        "外傭保費退款", "外傭保險賠償",
        "家傭保險賠償",
        "外傭機票退款", "家傭機票退款",
        "工人姐姐機票退款", "姐姐機票退款",
        "外傭簽證費退款", "家傭簽證費退款",
        "外傭費退款", "家傭費退款",
        // Round37 compile sweep 修 Round36：「退回」寫法
        // 以前跌做支出商戶／支出方向，退款要贏裸詞。
        "外傭中介費退回", "家傭中介費退回",
        "外傭機票退回", "外傭保險退回",
        "外傭簽證費退回", "退回外傭中介費",
        "domestic helper refund", "helper agency refund",
        "maid agency refund"
    ]

    private static let domesticHelperCategoryKeywords =
        domesticHelperExpenseKeywords + domesticHelperIncomeKeywords

    /// Round36：外傭訊息方向種類。開支同退款都歸家居。
    private enum DomesticHelperKind {
        case income, expense
    }

    /// 判斷訊息係邊種外傭交易，唔係回 nil。企喺僱主
    /// 角度：外傭月薪／膳食津貼／長期服務金係俾出去嘅
    /// 錢（裸簡寫都係支出）；自己份糧／膳食津貼／長期
    /// 服務金冇外傭字眼唔入，照舊薪金。捐款俾外傭
    /// （慈善雜費）、陪月月子（育兒家居）、託嬰幼稚園
    /// （教育）、照顧者／外傭津貼（收到嘅資助，薪金）、
    /// 信用卡還款全部唔入。商戶名優先：惠康買外傭膳食
    /// 照跟商戶表（跟 Round18–35 慣例）。次序重要：
    /// 明細明講實付／已付款嘅外傭費贏順帶提嘅退款
    /// （成筆係支出）；退款複合詞贏裸「外傭」支出詞。
    private static func domesticHelperKind(
        in lower: String, merchantLower: String = ""
    ) -> DomesticHelperKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "陪月", "月子", "託嬰", "托兒",
                               "幼稚園",
                               "照顧者津貼", "護老者津貼",
                               "長者照顧津貼", "carer allowance",
                               "外傭津貼", "家傭津貼",
                               "聘請外傭津貼", "helper allowance"]) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, domesticHelperCategoryKeywords) {
            return nil
        }
        // 實付先判只認明確費用複合詞，唔認裸「外傭／
        // 家傭」——退款複合詞要贏，唔俾裸詞＋已付款搶做
        // 支出（跟 Round36 compile sweep 護老修法一致）。
        if containsAny(lower, ["外傭月薪", "外傭薪金",
                               "外傭膳食津貼", "外傭伙食津貼",
                               "外傭中介費", "家傭中介費",
                               "僱傭中心", "外傭保險",
                               "外傭簽證費", "外傭機票",
                               "工人姐姐機票", "外傭驗身費",
                               "外傭長期服務金", "外傭開支",
                               "家傭月薪", "家傭開支"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, domesticHelperIncomeKeywords),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsAny(lower, domesticHelperIncomeKeywords) {
            return .income
        }
        // Round37 compile sweep 修 Round36：姐姐／僱傭中心
        // 收到月薪／中介費入賬係供應商收入，唔係自己俾
        // 外傭費（跟護老／移民供應商守衛一致）；有付款
        // 字眼先當外傭開支。退款複合詞上面已判收入，
        // 唔俾呢度吞咗。
        if containsAny(lower, domesticHelperExpenseKeywords),
           containsAny(lower, ["已入賬", "已入帳", "入賬",
                               "入帳", "到賬", "到帳", "到账",
                               "存入", "轉入", "收到",
                               "收款", "收入", "credited",
                               "received"]),
           !containsAny(lower, ["已付款", "付款成功", "已扣賬",
                                "已扣款", "轉賬成功"]) {
            return nil
        }
        if containsAny(lower, domesticHelperExpenseKeywords) {
            return .expense
        }
        return nil
    }


    /// Round37：香港學校開支用詞（家長／學生俾學校嘅
    /// 成套成本：學校雜費堂費特定用途費、直資私立國際
    /// 學校學費、學校債券提名權資本費建校費、小一中一
    /// 註冊留位學位申請、聯招毅進應用教育文憑、家教會
    /// 校友會費、學校午膳訂飯校巴費、校鞋學生手冊家課
    /// 冊、朗誦節音樂節校際比賽陸運會校隊樂團、模擬試
    /// 公開試文憑試劍橋英語鋼琴樂理考試、成績表副本
    /// 在學證明、學童牙科學生健康服務、暑期班升小一
    /// 幼小銜接奧數寫作足球班、專科網上補習月費），唔
    /// 開新分類，一律歸「教育」（跟 Round20 學費校服
    /// 書簿校巴午膳費一致）。以前呢啲用詞大半零命中：
    /// 家教會費／校友會費／聯招／毅進／校鞋／朗誦節／
    /// 陸運會／模擬試／暑期班／堂費／圖書費跌做其他＋
    /// 未知商戶、學校債券俾「債券」投資表搶做其他、
    /// 學童牙科俾牙科搶做醫療、學校雜費轉賬成功變
    /// 轉賬待確認。裸「班／債券／提名／堂／圖書」唔入
    /// 表——航班、一般債券投資、提名候選人、餐廳堂食、
    /// 圖書館借書都唔係學校開支，只認學校複合詞同
    /// 明確學校稱呼；學校薪金／捐款／飯堂／補習收入／
    /// 學生八達通／學生簽證／學歷認證／學生貸款喺
    /// schoolKind 排除。
    private static let schoolExpenseKeywords = [
        "學校開支", "學校支出", "學校費用", "學校雜費",
        "學校費", "學費雜費", "學費", "學校繳費",
        "校園繳費", "學費繳費", "繳費靈學費",
        "學校活動費", "學生活動費", "學校冷氣費",
        "特定用途費", "堂費", "圖書費", "學校圖書費",
        "學校電腦費", "實驗室費", "學校保險", "校園保險",
        "學校債券", "學校資本債券", "資本債券",
        "學校提名權", "提名權費", "提名權",
        "學校資本費", "建校費", "校舍發展費",
        "學校發展費", "學校按金", "入學按金",
        "小一註冊費", "中一註冊費", "小一註冊",
        "中一註冊", "入學註冊費", "入學報名費",
        "學校報名費", "入學面試費", "學位申請費",
        "申請學位費", "叩門費", "留位費",
        "學校留位費", "幼稚園留位費", "學位留位費",
        "直資學校", "私立學校", "國際學校",
        "資助學校", "官立學校", "特殊學校", "寄宿學校",
        "大學學費", "大學雜費", "聯招申請費",
        "聯招報名費", "聯招費", "jupas",
        "毅進文憑", "毅進學費", "應用教育文憑",
        "副學士學費", "高級文憑學費", "學士學位學費",
        "持續進修課程費", "進修課程費",
        "學校午膳費", "學校午膳", "訂飯費", "學校訂飯",
        "午膳供應商", "校巴費", "校車費", "學生接送費",
        "校鞋", "校褸", "校服費", "體育服費",
        "學生手冊", "家課冊", "功課袋", "通告費",
        "教科書費", "書簿費", "練習簿費", "文具費",
        "家教會費", "家教會", "家長教師會費",
        "家長教師會", "校友會費", "校友會",
        "朗誦節", "音樂節", "校際比賽", "陸運會",
        "水運會", "校隊費", "校隊", "樂團費",
        "學校樂團", "合唱團費", "學校合唱團",
        "學校樂器", "模擬試", "模擬考試", "公開試",
        "文憑試", "劍橋英語", "abrsm", "鋼琴考試",
        "樂理考試", "成績表副本", "在學證明",
        "畢業證書費", "學校畢業費", "畢業費",
        "學童牙科", "學生健康服務", "學校疫苗",
        "學校牙科",
        "暑期班", "暑期課程", "升小一預備班",
        "升小一班", "幼小銜接", "升中預備班",
        "奧數班", "寫作班", "閱讀班", "拼音班",
        "phonics班", "phonics課程", "足球班",
        "籃球班", "羽毛球班", "網球班", "圍棋班",
        "象棋班", "書法班", "戲劇班", "唱歌班",
        "結他班", "鼓班", "體操班", "溜冰班",
        "專科補習", "網上補習", "補習月費",
        "一對一補習", "小組補習", "補習費",
        "school fee", "school fees", "school expense",
        "school expenses", "school debenture",
        "nomination right", "capital levy",
        "school bus fee", "school lunch", "pta fee",
        "alumni association fee", "summer class",
        "mock exam", "public exam", "piano exam",
        "student handbook", "school shoes",
        "school uniform fee",
        "學校", "幼稚園", "小學", "中學", "school"
    ]

    /// Round37：學校債券／提名權／學費／留位費／校巴
    /// 費／午膳費退款係收入，跟返開支分類「教育」（同
    /// 學費退款 Round20 慣例），唔當薪金、唔當投資
    /// 賣出。以前「學校債券退款 HKD 500,000 已入賬」
    /// 分類俾債券投資表搶做其他。
    private static let schoolRefundKeywords = [
        "學校債券退款", "學校債券退回", "提名權退款",
        "提名權退回", "學校按金退回", "學校按金退款",
        "學費退款", "學校雜費退款", "學校費退款",
        "留位費退款", "校巴費退款", "校車費退款",
        "午膳費退款", "訂飯費退款", "家教會費退款",
        "暑期班退款", "補習費退款", "考試費退款",
        "學校退款", "入學費退款", "註冊費退款",
        "聯招費退款",
        // Round38 compile sweep 修 Round37：「退回」寫法
        // 以前只有債券／提名權／按金認到，學費退回／
        // 學校雜費退回俾 schoolKind 判做支出商戶。
        "學校雜費退回", "學校費退回", "學費退回",
        // Round41 compile sweep 修 Round40：學校保險退
        // 款／退回以前俾 schoolKind 判做支出商戶。
        "學校保險退款", "學校保險退回",
        "校園保險退款", "校園保險退回",
        "留位費退回", "校巴費退回", "校車費退回",
        "午膳費退回", "訂飯費退回", "家教會費退回",
        "暑期班退回", "補習費退回", "考試費退回",
        "入學費退回", "註冊費退回", "聯招費退回",
        "debenture refund", "tuition refund",
        "school fee refund", "school refund"
    ]

    /// Round37：學生津貼／上網費津貼／書簿車船津貼／
    /// 學費津貼／學生資助／獎學金助學金／持續進修基金
    /// 資助發還係政府收入，歸「薪金」（跟 Round20 獎
    /// 學金學生資助慣例），唔俾學費教育表搶做支出、
    /// 唔俾「基金」搶做投資其他。以前學生津貼／上網
    /// 費津貼／持續進修基金全 repo 零命中，靠裸「津
    /// 貼」啱啱好歸薪金但商戶抽唔到、方向唔肯定嗰陣
    /// 變轉賬待確認。
    private static let schoolAllowanceKeywords = [
        "學生津貼", "學童津貼", "開學津貼",
        "上網費津貼", "學校書簿津貼", "書簿津貼",
        "學生車船津貼", "車船津貼", "幼稚園學費津貼",
        "學費津貼", "學生資助", "學生財務資助",
        "獎學金", "助學金", "學費資助",
        "持續進修基金資助", "持續進修基金發還",
        "持續進修基金撥款", "進修基金資助", "進修資助",
        "student allowance", "student grant",
        "scholarship", "bursary",
        "continuing education fund subsidy"
    ]

    /// Round37：學校俾老師嘅糧係教師收入，歸「薪金」，
    /// 唔係家長俾學校嘅教育開支；schoolKind 排除，
    /// classify／isKnownExpenseMerchant 另外認返薪金。
    private static let schoolSalaryKeywords = [
        "學校薪金", "學校月薪", "教師薪金", "教師月薪",
        "老師薪金", "大學薪金",
        "school salary", "teacher salary"
    ]

    private static let schoolCategoryKeywords =
        schoolExpenseKeywords + schoolRefundKeywords
        + schoolAllowanceKeywords

    /// Round37：學校訊息方向種類。開支同退款歸教育，
    /// 津貼資助歸薪金。
    private enum SchoolKind {
        case expense, refund, allowance
    }

    /// 判斷訊息係邊種學校交易，唔係回 nil。企喺家長／
    /// 學生角度：學校雜費／債券／家教會費係俾出去嘅
    /// 錢（裸簡寫都係支出）；退款跟返教育、學生津貼
    /// 歸薪金。學校薪金（教師收入）、捐款俾學校（慈
    /// 善雜費）、學校飯堂小食部（餐飲）、補習收入
    /// （副業薪金）、學生八達通（交通）、學生簽證／
    /// 學歷認證（移民雜費）、學生貸款（債務教育）、
    /// 託嬰陪月（育兒）、寵物學校（雜費）、信用卡還
    /// 款全部唔入。商戶名優先：惠康買校鞋照跟商戶表
    /// （跟 Round18–36 慣例）。次序重要：明細明講實
    /// 付／已付款嘅學校雜費贏順帶提嘅退款／津貼（成
    /// 筆係支出）；退款／津貼複合詞贏裸「學校／學費」
    /// 支出詞。學校收到雜費入賬係供應商收入，冇付款
    /// 字眼嗰陣唔入呢度（方向交返通用判斷），但分類
    /// 嗰陣 allowSupplierIncome 照歸教育，唔俾債券投
    /// 資表搶走。
    private static func schoolKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> SchoolKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "donation", "donate",
                               "學校飯堂", "學校食堂", "小食部",
                               "school canteen",
                               "補習收入", "教琴收入",
                               "學校收入", "學費收入",
                               "服務收入", "費收入",
                               "學生八達通", "student octopus",
                               "學生簽證", "學歷認證",
                               "學生貸款", "學貸", "student loan",
                               "學校儲蓄", "教育基金", "教育儲蓄",
                               "學費儲蓄",
                               "託嬰", "托兒", "陪月", "寵物",
                               // Round42 compile sweep 修
                               // Round41：健身／瑜伽／普拉
                               // 提／教練堂費含裸「堂費」，
                               // 以前俾學校預檢搶做教育，
                               // 唔係學校堂費；興趣堂費同
                               // 理。兒童班冇堂費字眼照舊
                               // 教育。
                               "健身堂費", "瑜伽堂費",
                               "瑜珈堂費", "普拉提堂費",
                               "教練堂費", "興趣堂費",
                               "鋼琴堂費", "結他堂費",
                               "音樂堂費", "舞蹈堂費"]
                       + schoolSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, schoolCategoryKeywords) {
            return nil
        }
        // 實付先判只認明確費用複合詞，唔認裸「學校／
        // 學費」——退款／津貼複合詞要贏，唔俾裸詞＋已
        // 付款搶做支出（跟 Round36 外傭修法一致）。
        if containsAny(lower, ["學校雜費", "學校開支",
                               "學校債券", "提名權",
                               "家教會費", "訂飯費",
                               "校巴費", "暑期班",
                               "補習費", "小一註冊費",
                               "中一註冊費", "聯招申請費",
                               "學校午膳費", "朗誦節"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsAny(lower, schoolRefundKeywords) {
            return .refund
        }
        if containsAny(lower, schoolAllowanceKeywords) {
            return .allowance
        }
        if containsAny(lower, schoolExpenseKeywords) {
            // 學校收到雜費／債券入賬係供應商收入，唔係
            // 家長支出；有付款／轉賬成功字眼先當支出。
            // Round39 compile sweep：裸「入賬／入帳／
            // 到賬」都係供應商收入（以前學校雜費入賬判
            // 做家長支出）；回 .refund（收入方向、跟返
            // 教育）而唔係 nil——nil 嗰陣 parse 方向距離
            // 打和會俾已知消費商戶拗返做支出。
            // Round40 compile sweep：存入／到帳／轉入同
            // 入賬一樣係供應商收入（以前學校雜費存入判做
            // 家長支出）。
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳", "到账",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款",
                                    "轉賬成功", "轉帳成功"]) {
                return .refund
            }
            return .expense
        }
        return nil
    }

    /// Round38：香港喪禮開支用詞（屋企人白事嘅成套
    /// 成本：殯儀館靈堂守夜出殯、棺木壽衣遺體接送
    /// 防腐化妝、火葬土葬墓地墓碑、骨灰龕位靈位牌位
    /// 管理年費、花圈花牌帛金吉儀回禮、香燭紙紮祭品
    /// 掃墓拜祭、打齋超度法事破地獄、喪宴纓紅宴解穢
    /// 酒、死亡登記證副本火葬許可證、龕位墓地申請、
    /// 生前殯儀計劃預繳、喪禮訂金尾款），唔開新分類，
    /// 一律歸「社交」（跟 Round25 婚禮／帛金人情一致，
    /// 紅白事同屬社交）。以前呢啲用詞全 repo 零命中
    /// （得帛金）：殯儀費／龕位費／花圈／打齋跌做其他
    /// ＋未知商戶、墓地管理費俾管理費搶做家居、靈位
    /// 年費俾年費搶做訂閱、喪宴俾酒樓搶做餐飲、帛金
    /// 轉賬成功變轉賬待確認。裸「死亡／墓／靈／花」唔
    /// 入表——死亡保險、墓園旅行、靈活、花店買花都唔
    /// 係喪禮開支，只認明確複合詞；殯儀館薪金／恩恤
    /// 金、捐款、寵物火化、人壽保險賠償、遺產遺囑喺
    /// funeralKind 排除。
    private static let funeralExpenseKeywords = [
        "喪禮開支", "喪事開支", "白事開支", "殯葬開支",
        "殯儀開支", "喪禮費", "殯儀費", "殯儀館費",
        "殯儀服務費", "殯葬費", "殮葬費", "喪葬費",
        "帛事費", "喪事費", "白事費", "喪禮訂金",
        "殯儀訂金", "龕位訂金", "墓地訂金", "喪禮尾款",
        "殯儀尾款", "生前殯儀契約", "預繳殯儀費",
        "殯儀計劃", "殯儀館", "殯儀公司", "長生店",
        "壽衣店", "靈堂租用", "靈堂費", "守夜場地費",
        "告別式場地費", "追思會場地費", "追悼會場地費",
        "棺木費", "棺材費", "棺木", "棺材", "壽衣",
        "遺體接送費", "遺體運送費", "遺體接送",
        "遺體防腐費", "遺體化妝費", "入殮費",
        "出殯費", "守夜費", "辭靈費",
        "火葬費", "火化費", "火葬場費", "土葬費",
        "下葬費", "墓地費", "墓穴費", "墓碑費",
        "墓地管理費", "墓園管理費", "墓地", "墓碑",
        "骨灰龕位", "骨灰龕費", "骨灰龕", "龕位費",
        "龕位年費", "龕位管理費", "骨灰位費", "骨灰盅",
        "靈位費", "靈位年費", "牌位費", "祖先牌位",
        "神主牌", "龕位", "靈位",
        "花圈費", "花圈", "花牌費", "帛金", "吉儀",
        "喪禮回禮", "白事回禮", "香燭費", "香燭",
        "紙紮費", "紙紮", "祭品費", "祭品",
        "拜祭用品", "掃墓祭品", "祭祖用品", "掃墓開支",
        "打齋費", "打齋", "超度法事", "法事費",
        "破地獄", "喃嘸師傅費", "誦經費", "功德法事",
        "喪宴", "纓紅宴", "解穢酒", "帛事酒席",
        "喪禮酒席", "死亡登記費", "死亡證副本費",
        "死亡證明費", "火葬許可證費", "土葬許可證費",
        "骨灰龕申請費", "龕位申請費", "墓地申請費",
        "funeral expense", "funeral expenses",
        "funeral fee", "funeral service",
        "cremation fee", "burial fee",
        "columbarium niche", "columbarium fee",
        "coffin", "casket", "funeral wreath",
        "condolence money",
        "喪禮", "葬禮", "殯儀", "殯葬", "白事", "帛事",
        "funeral", "cremation"
    ]

    /// Round38：收到帛金同殯儀費／龕位／墓地／火葬費
    /// 退款係收入，跟返開支分類「社交」（同禮金收入
    /// Round25 慣例），唔當薪金。裸「帛金」唔入呢度
    /// ——俾帛金嗰陣係支出，方向由入賬／退款字眼決定
    /// （見 parse 喪禮覆寫）。以前「收到帛金 HKD
    /// 5,000」冇方向詞變轉賬待確認。
    private static let funeralIncomeKeywords = [
        "收到帛金", "帛金收入", "收帛金",
        "殯儀費退款", "喪禮費退款", "殯儀訂金退款",
        "喪禮訂金退款", "龕位退款", "墓地退款",
        "骨灰龕退款", "靈位退款", "火葬費退款",
        "喪禮退款", "殯葬費退款", "殮葬費退款",
        "花圈退款", "殯儀退款", "帛金退款",
        // 「退回」寫法同退款一樣係收入（跟 Round38
        // compile sweep 修學校退回一致，唔好重蹈）。
        "殯儀費退回", "喪禮費退回", "龕位退回",
        "墓地退回", "骨灰龕退回", "殯儀訂金退回",
        "靈位退回", "火葬費退回", "花圈退回",
        "帛金退回",
        "funeral refund", "cremation refund",
        "condolence money received"
    ]

    /// Round38：殮葬費津貼／喪葬津貼／殮葬補助係政府
    /// 收入（綜援殮葬費津貼），歸「薪金」（跟學生津貼
    /// Round37 慣例），唔俾殮葬費支出表搶走。以前全
    /// repo 零命中，靠裸「津貼」啱啱好歸薪金但商戶抽
    /// 唔到、方向唔肯定嗰陣變轉賬待確認。
    private static let funeralAllowanceKeywords = [
        "殮葬費津貼", "喪葬津貼", "殮葬津貼",
        "殮葬補助", "喪葬補助", "殮葬費補助",
        "綜援殮葬費",
        "burial grant", "funeral grant",
        "funeral allowance"
    ]

    /// Round38：殯儀館俾員工嘅糧、喪假薪酬、僱主恩恤
    /// 金／撫恤金係收入，歸「薪金」，唔係屋企人俾嘅
    /// 喪禮開支；funeralKind 排除，classify／
    /// isKnownExpenseMerchant 另外認返薪金。
    private static let funeralSalaryKeywords = [
        "殯儀館薪金", "殯儀薪金", "喪假薪酬",
        "喪假工資", "恩恤金", "撫恤金",
        "funeral salary", "compassionate leave pay"
    ]

    private static let funeralCategoryKeywords =
        funeralExpenseKeywords + funeralIncomeKeywords
        + funeralAllowanceKeywords

    /// Round38：喪禮訊息方向種類。開支同收到帛金／
    /// 退款歸社交，殮葬費津貼歸薪金。
    private enum FuneralKind {
        case expense, income, allowance
    }

    /// 判斷訊息係邊種喪禮交易，唔係回 nil。企喺家屬
    /// 角度：殯儀費／龕位費／帛金係俾出去嘅錢（裸簡
    /// 寫都係支出）；收到帛金／退款跟返社交、殮葬費
    /// 津貼歸薪金。殯儀館薪金／恩恤金（薪金）、捐款
    /// （慈善雜費）、寵物火化善終（雜費）、人壽保險
    /// 賠償（家居）、遺產遺囑遺贈（其他／慈善）、殯
    /// 儀儲蓄基金（自己戶口搬移）、信用卡還款全部唔
    /// 入。商戶名優先：惠康買香燭照跟商戶表（跟
    /// Round18–37 慣例）。次序重要：明細明講實付／已
    /// 付款嘅殯儀費贏順帶提嘅帛金收入（成筆係支出）；
    /// 收到帛金／退款／津貼複合詞贏裸「殯儀／帛金」
    /// 支出詞。殯儀館收到殯儀費入賬係供應商收入，冇
    /// 付款字眼嗰陣唔入呢度（方向交返通用判斷），但
    /// 分類嗰陣 allowSupplierIncome 照歸社交。
    private static func funeralKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> FuneralKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "donation", "donate",
                               "寵物", "人壽保險", "保險賠償",
                               "遺產", "遺囑", "遺贈",
                               "殯儀儲蓄", "喪禮儲蓄",
                               "殯儀基金", "喪禮基金",
                               "費收入", "服務收入"]
                       + funeralSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, funeralCategoryKeywords) {
            return nil
        }
        // 實付先判只認明確費用複合詞，唔認裸「殯儀／
        // 帛金」——收到帛金／退款／津貼複合詞要贏，唔
        // 俾裸詞＋已付款搶做支出（跟 Round37 學校修法
        // 一致）。
        if containsAny(lower, ["殯儀費", "喪禮費",
                               "喪禮開支", "白事開支",
                               "龕位費", "墓地費",
                               "火葬費", "花圈費",
                               "喪禮訂金", "殯儀訂金"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsAny(lower, funeralIncomeKeywords) {
            return .income
        }
        if containsAny(lower, funeralAllowanceKeywords) {
            return .allowance
        }
        if containsAny(lower, funeralExpenseKeywords) {
            // 殯儀館收到殯儀費／家屬收到帛金入賬係收入，
            // 唔係俾出去嘅支出；有付款／轉賬成功字眼先
            // 當支出。Round39 compile sweep：裸「入賬／
            // 入帳／到賬」都係供應商收入（以前殯儀費入
            // 賬／帛金入賬判做俾出去嘅支出）；回 .income
            // 而唔係 nil——nil 嗰陣 parse 方向距離打和
            // 會俾已知消費商戶拗返做支出（帛金已入賬
            // 以前就係咁錯判）。
            // Round40 compile sweep：存入／到帳／轉入同
            // 入賬一樣係供應商收入（以前殯儀費存入／律師
            // 費到帳判做俾出去嘅支出）。
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳", "到账",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }


    /// Round39：香港法律開支用詞（律師樓諮詢顧問、出庭
    /// 聆訊、離婚家事訴訟、遺囑平安紙持久授權書遺產承
    /// 辦、小額錢債勞資土地審裁處、法庭罰款、調解仲裁、
    /// 法援分擔費、保釋金、破產清盤呈請、律師訂金尾
    /// 款），唔開新分類，一律歸「其他」（跟律師費／離婚
    /// 律師費／遺囑律師費既有慣例，同稅務投資一致）。
    /// 以前呢啲用詞全 repo 零命中（得律師費跌做其他＋
    /// 未知商戶）：訴訟費／法庭費／調解費／法援分擔費
    /// 方向唔肯定變轉賬待確認、法律顧問費俾顧問費搶做
    /// 薪金／雜費、律師費轉賬成功變自己戶口轉賬。裸
    /// 「法」唔入表——法國餐廳、書法班都唔係法律開支，
    /// 只認明確複合詞同裸「律師／法律／訴訟」簡寫；買
    /// 樓／移民／證婚律師費、公證費、定額罰款、保險賠
    /// 償、律師薪金喺 legalKind 排除。
    private static let legalExpenseKeywords = [
        "法律開支", "法律費用", "法律費", "律師費",
        "律師樓費", "法律諮詢費", "法律咨詢費",
        "法律諮詢", "法律顧問費", "事務律師費",
        "大律師費", "出庭費", "聆訊費", "律師訂金",
        "律師尾款", "法律訂金", "律師會費",
        "離婚律師費", "離婚訴訟費", "家事訴訟費",
        "撫養權訴訟費", "遺囑律師費", "遺囑費",
        "立遺囑費", "平安紙費", "平安紙", "遺囑認證費",
        "離婚呈請費", "法庭登記費", "律師信費",
        "持久授權書費",
        "授權書費", "遺產承辦費", "遺產管理費",
        "遺產律師費", "訴訟費", "訟費", "法庭費",
        "法庭收費", "入稟費", "申索費", "小額錢債費",
        "小額錢債審裁處", "勞資審裁處費", "勞資審裁處",
        "土地審裁處費", "家事法庭費", "區域法院費",
        "高等法院費", "裁判法院費", "法庭罰款",
        "法院罰款", "法庭傳票費", "傳票費",
        "強制令申請費", "禁制令申請費", "扣押令費",
        "調解費", "仲裁費", "調解員費", "仲裁員費",
        "和解律師費", "支付和解金", "支付賠償金",
        "賠償支出", "支付訟費", "訟費支出",
        "法援分擔費", "法律援助分擔費", "法律援助費",
        "法援費", "法律援助申請費", "保釋金",
        "保釋擔保金", "法庭保釋金", "破產呈請費",
        "破產申請費", "清盤呈請費", "合約審閱費",
        "合約律師費", "宣誓費", "監誓費", "聲明書費",
        "legal fee", "legal fees", "legal expense",
        "legal expenses", "lawyer fee", "solicitor fee",
        "barrister fee", "court fee", "court fees",
        "litigation fee", "mediation fee",
        "arbitration fee", "legal aid contribution",
        "bail money", "will drafting fee",
        "divorce lawyer",
        "律師樓", "律師行", "法律顧問", "律師",
        "法律", "訴訟", "調解", "仲裁", "罰款"
    ]

    /// Round39：賠償金／和解金／訟費補償同律師費／法庭
    /// 費退款、保釋金退回係收入，跟返開支分類「其他」
    /// （同投資收入慣例），唔當薪金。裸「賠償金／和解
    /// 金」入呢度——收到嗰陣先係呢個寫法，俾出去寫
    /// 「支付賠償金／支付和解金」（legalKind 先判支出
    /// 複合詞）。以前「賠償金 HKD 50,000」冇方向詞變
    /// 轉賬待確認。保險賠償喺 legalKind 排除，照跟保
    /// 險分類（家居／醫療）。
    private static let legalIncomeKeywords = [
        "收到賠償金", "賠償金收入", "賠償金",
        "收到和解金", "和解金收入", "和解金",
        "訟費補償", "收回訟費", "訟費收入",
        "律師費退款", "律師費退回", "法律費用退款",
        "法律費退款", "法庭費退款", "訴訟費退款",
        "調解費退款", "仲裁費退款", "保釋金退回",
        "保釋金退款", "退回保釋金", "收到遺產",
        // Round40 compile sweep 修 Round39：「退回」寫
        // 法同退款一樣係收入（跟學校／喪禮退回一致）——
        // 以前法庭費退回／調解費退回／律師訂金退款判做
        // 支出商戶，捷徑 fallback 當俾出去嘅支出、商戶
        // 抽短詞；收賠償金／收和解金同收帛金一致。
        "法庭費退回", "訴訟費退回", "調解費退回",
        "仲裁費退回", "法律費用退回", "法律費退回",
        "法律顧問費退款", "法律顧問費退回",
        "律師訂金退款", "律師訂金退回",
        "律師尾款退款", "律師尾款退回",
        "遺囑費退款", "遺囑費退回", "平安紙費退款",
        "法援分擔費退款", "法援分擔費退回",
        "收賠償金", "收和解金",
        "遺產收入", "收到遺贈", "遺贈收入",
        "法援資助", "法律援助資助", "賠償收入",
        "和解收入",
        "compensation received", "settlement received",
        "legal fee refund", "court fee refund",
        "bail refund", "inheritance received"
    ]

    /// Round39：律師／法律顧問俾人請嘅糧同接案收入係收
    /// 入，歸「薪金」，唔係自己俾嘅法律開支；legalKind
    /// 排除，classify／isKnownExpenseMerchant 另外認返
    /// 薪金。
    private static let legalSalaryKeywords = [
        "律師薪金", "律師工資", "律師人工", "律師津貼",
        "法律顧問收入", "法律顧問費收入", "律師收入",
        "律師費收入", "法律服務收入",
        "solicitor salary", "lawyer salary"
    ]

    private static let legalCategoryKeywords =
        legalExpenseKeywords + legalIncomeKeywords

    /// Round39：法律訊息方向種類。開支同賠償金／和解
    /// 金／退款一律歸其他。
    private enum LegalKind {
        case expense, income
    }

    /// 判斷訊息係邊種法律交易，唔係回 nil。企喺當事人
    /// 角度：律師費／訴訟費／法庭罰款係俾出去嘅錢（裸
    /// 簡寫都係支出）；賠償金／和解金／退款跟返其他。
    /// 買樓律師費（家居）、移民律師費（雜費）、證婚律
    /// 師費（社交）、公證費（雜費）、定額／交通／圖書
    /// 館罰款（交通／教育）、保險賠償（家居／醫療）、
    /// 贍養費（家居）、法律課程（教育）、工傷賠償、律
    /// 師薪金（薪金）、捐款（慈善雜費）、信用卡還款全
    /// 部唔入。商戶名優先：惠康買法律書照跟商戶表（跟
    /// Round18–38 慣例）。次序重要：支付賠償金／和解
    /// 金複合詞同實付律師費贏裸「賠償金」收入詞；賠償
    /// 金／和解金退款複合詞贏裸「律師／法律」支出詞。
    /// 律師樓收到律師費入賬係供應商收入，冇付款字眼嗰
    /// 陣唔入呢度（方向交返通用判斷），但分類嗰陣
    /// allowSupplierIncome 照歸其他。
    private static func legalKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> LegalKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "donation", "donate",
                               "買樓", "樓宇買賣", "物業買賣",
                               "置業律師", "按揭律師",
                               "移民", "證婚", "結婚註冊",
                               "婚姻登記", "公證費", "文件公證",
                               "外傭", "家傭", "僱傭中心",
                               "定額罰款", "交通罰款",
                               "圖書館罰款", "超速罰款",
                               "衝紅燈", "違例泊車", "違泊",
                               "抄牌", "罰單",
                               "保險賠償", "人壽保險",
                               "法律保險", "律師保險",
                               "贍養費", "法律課程", "法律學位",
                               "法律碩士", "法律文憑", "法學課程",
                               "法律教科書", "工傷賠償",
                               "僱員補償"]
                       + legalSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsAny(merchantLower, legalCategoryKeywords) {
            return nil
        }
        // 支付賠償金／和解金／訟費係俾出去，贏裸「賠償
        // 金／和解金」收入詞；賠償金已付款（冇收到／入
        // 賬）同理係支出。
        if containsAny(lower, ["支付和解金", "支付賠償金",
                               "賠償支出", "支付訟費",
                               "訟費支出"]) {
            return .expense
        }
        if containsAny(lower, ["賠償金", "和解金"]),
           containsAny(lower, ["已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳", "收到",
                                "credited", "received"]) {
            return .expense
        }
        // 實付先判只認明確費用複合詞，唔認裸「律師／法
        // 律」——賠償金／退款複合詞要贏，唔俾裸詞＋已付
        // 款搶做支出（跟 Round37–38 修法一致）。
        if containsAny(lower, ["律師費", "法律費用",
                               "法律開支", "訴訟費",
                               "法庭費", "調解費",
                               "仲裁費", "律師訂金"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsAny(lower, legalIncomeKeywords) {
            return .income
        }
        if containsAny(lower, legalExpenseKeywords) {
            // 律師樓收到律師費入賬係供應商收入，唔係俾
            // 出去嘅支出；有付款／轉賬成功字眼先當支出。
            // 裸「入賬／入帳／到賬」都係供應商收入（跟
            // Round39 funeral sweep 一致）；回 .income
            // 而唔係 nil——nil 嗰陣 parse 方向距離打和會
            // 俾已知消費商戶拗返做支出。
            // Round40 compile sweep：存入／到帳／轉入同
            // 入賬一樣係供應商收入（以前殯儀費存入／律師
            // 費到帳判做俾出去嘅支出）。
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳", "到账",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round40：香港保險公司／品牌（友邦／宏利／保誠／
    /// 永明／富衛／安盛／蘇黎世／保柏／信諾／滙豐人壽／
    /// 恒生保險／藍十字／中國人壽／平安保險／保泰／
    /// OneDegree／眾安保險等）。以前品牌名全 repo 零命
    /// 中（得宏利保險靠商戶標籤、宏利強積金）：裸「友邦
    /// HKD 1,200」未知商戶＋其他＋轉賬待確認，英文
    /// MANULIFE 保費都抽唔到商戶。唔用裸銀行名（滙豐／
    /// 恒生／中銀／眾安／平安）：嗰啲係銀行／平安鐘／
    /// 平安紙，只認保險複合名；強積金喺 insuranceKind
    /// 排除，宏利強積金唔會變保險開支。
    private static let insuranceBrandKeywords = [
        "友邦保險", "友邦", "宏利保險", "宏利",
        "保誠保險", "保誠", "永明金融", "永明",
        "富衛保險", "富衛", "安盛保險", "安盛",
        "蘇黎世保險", "蘇黎世", "保柏", "信諾",
        "滙豐人壽", "恒生保險", "藍十字",
        "中國人壽", "國壽", "平安保險", "中國平安",
        "保泰", "眾安保險", "萬通保險", "萬通",
        "富通保險", "富通", "忠意保險", "忠意",
        "大都會人壽", "安達保險", "安達",
        "安聯保險", "安聯", "三井住友",
        "昆士蘭保險", "利寶保險", "東京海上",
        "日本財產", "美國國際集團", "中銀人壽",
        "中銀保險", "大新保險", "東亞人壽",
        "永隆保險", "泰康人壽", "泰康",
        "中國太平", "太平人壽", "周大福人壽",
        "立橋保險", "標準人壽",
        "aia", "manulife", "prudential", "sun life",
        "fwd", "axa", "zurich", "bupa", "cigna",
        "hsbc life", "hang seng insurance",
        "blue cross", "china life", "ping an insurance",
        "bowtie", "onedegree", "za insurance",
        "yf life", "ft life", "generali", "metlife",
        "chubb", "allianz", "msig", "qbe",
        "liberty insurance", "tokio marine", "sompo",
        "aig", "boc life", "boc insurance",
        "dah sing insurance", "bea life",
        "wing lung insurance", "taikang",
        "china taiping", "ctf life", "well link",
        "standard life"
    ]

    /// Round40：香港保險開支用詞（人壽／儲蓄／投連／
    /// 醫療住院危疾自願醫保／意外旅遊／家居火險按揭／
    /// 車保寵物學生外傭／責任勞工僱員補償／團體商舖／
    /// 保費續保投保徵費），唔開新分類，按性質分（見
    /// insuranceCategory）。以前得一般「保險／保費」跌
    /// 家居、醫療類保險靠 Round19 表、車保寵物學生外傭
    /// 靠各自輪次：壽險／醫保／危疾裸簡寫、旅遊意外責
    /// 任勞工保險、退保滿期紅利、品牌名全部冇方向覆
    /// 寫，保費轉賬成功變自己戶口轉賬、保額快照當支
    /// 出爆數。裸「保」唔入表——保溫杯、保護貼都唔係
    /// 保險，只認明確複合詞同裸「保險／保費／保單／壽
    /// 險／醫保／危疾／續保」簡寫；裸英文 premium 唔入
    /// 表（Netflix premium 係訂閱），只認 insurance
    /// premium 等複合詞。
    private static let insuranceExpenseKeywords = [
        "保險費", "保費", "首期保費", "續期保費",
        "續保費", "保單保費", "附加保費", "保費徵費",
        "保險徵費", "投保費", "投保申請費",
        "保險申請費", "保單費", "保單行政費",
        "保單復效費", "復效保費", "核保費",
        // Round41 compile sweep 修 Round40：保險顧問費／
        // 經紀費／代理費係俾顧問經紀嘅開支（唔係佣金收
        // 入），以前只靠裸「保險」認到、商戶抽唔到全名。
        "保險顧問費", "保險經紀費", "保險代理費",
        "人壽保險", "壽險", "終身壽險", "定期壽險",
        "儲蓄保險", "儲蓄壽險", "投資相連保險",
        "投連險", "萬用壽險", "教育保險",
        "婚禮保險", "結婚保險",
        "意外保險", "旅遊保險", "家居保險",
        "住宅保險", "火險", "大廈保險", "按揭保險",
        "醫療保險", "住院保險", "危疾保險",
        "自願醫保", "癌症保險", "心臟病保險",
        "中風保險", "傷殘保險", "收入保障保險",
        "入息保障保險", "長期護理保險",
        "生育保險", "孕婦保險", "嬰兒醫療保險",
        "兒童醫療保險", "團體保險", "團體醫療保險",
        "公司保險", "商舖保險", "生意保險",
        "公眾責任保險", "第三者責任保險",
        "責任保險", "勞工保險", "僱員補償保險",
        "僱員補償保費", "專業責任保險",
        "董事責任保險", "貨運保險", "水險",
        "手機保險", "電子產品保險", "寵物保險",
        "汽車保險", "車輛保險", "私家車保險",
        "第三者保險", "車保", "學生保險",
        "學校保險", "學童保險", "外傭保險",
        "家傭保險", "傭工保險", "搬屋保險",
        "移民保險", "法律保險", "律師保險",
        "年金保費", "退休保險", "延期年金保費",
        "合資格延期年金", "扣稅年金",
        "保險", "保單", "醫保", "危疾", "續保",
        "insurance premium", "life insurance",
        "medical insurance", "health insurance",
        "hospital insurance",
        "critical illness insurance",
        "critical illness", "travel insurance",
        "home insurance", "household insurance",
        "fire insurance", "mortgage insurance",
        "pet insurance", "motor insurance",
        "car insurance", "student insurance",
        "school insurance", "accident insurance",
        "personal accident", "liability insurance",
        "employees compensation insurance",
        "group insurance", "savings insurance",
        "investment-linked insurance", "ilas",
        "whole life insurance", "term life insurance",
        "insurance policy", "policy premium",
        "premium payment", "insurance fee",
        "insurance charge", "vhis", "qdap",
        "insurance"
    ]

    /// Round40：保險賠償／理賠／保費退款／退保金／滿
    /// 期金／生存金／保單紅利係收入，跟返保險性質分
    /// 類（醫療賠償醫療、車保退款交通、寵物賠償雜
    /// 費、人壽賠償家居），唔當薪金。裸「賠償金／和解
    /// 金」唔入呢度——嗰啲係法律賠償（其他），只認保
    /// 險複合詞；裸「紅利」都唔入，只認保單／保險紅
    /// 利。以前「保險賠償 HKD 50,000」靠入賬字眼先判
    /// 收入，裸簡寫變轉賬待確認。
    private static let insuranceIncomeKeywords = [
        "保險賠償", "保險賠付", "理賠金", "理賠款",
        "索償賠付", "危疾賠償", "住院賠償",
        "醫療賠償", "意外賠償", "車保賠償",
        "家居保險賠償", "寵物保險賠償",
        "人壽保險賠償", "醫療保險賠償",
        "住院現金賠償", "醫院現金賠償",
        "理賠成功", "索償成功",
        "保費退款", "保費退回", "保險費退款",
        "保險費退回", "車保退款", "退保金",
        // Round41 compile sweep 修 Round40：「退回」同
        // 各類保險退款複合詞以前俾 insuranceKind 判做
        // 支出商戶（跟 Round40 法律退回修法一致）。
        "車保退回", "醫療保險退款", "醫療保險退回",
        "寵物保險退款", "寵物保險退回",
        "家居保險退款", "家居保險退回",
        "旅遊保險退款", "旅遊保險退回",
        "人壽保險退款", "人壽保險退回",
        "意外保險退款", "意外保險退回",
        "學生保險退款", "學生保險退回",
        "退保退款", "退保款", "滿期金", "期滿金",
        "滿期保險金", "生存金", "保單紅利",
        "保險紅利", "保單派息",
        "insurance claim", "insurance payout",
        "claim payout", "premium refund",
        "insurance refund", "surrender payout",
        "maturity benefit", "policy dividend"
    ]

    /// Round40：保險代理／經紀佣金同保險公司薪金係收
    /// 入，歸「薪金」，唔係自己俾嘅保費；insuranceKind
    /// 排除，classify／isKnownExpenseMerchant 另外認
    /// 返薪金。保險經紀費（俾經紀嘅費）唔入呢度，照
    /// 保險開支。
    private static let insuranceSalaryKeywords = [
        "保險佣金", "保險代理佣金", "保險經紀佣金",
        "保險代理收入", "保險經紀收入",
        "保險公司薪金", "保險公司工資",
        // Round41 compile sweep 修 Round40：保險工資／
        // 保險收入／保險員工薪金以前俾裸「保險」判做家
        // 居開支，唔係員工收入。
        "保險工資", "保險收入", "保險員工薪金",
        "理財顧問佣金", "理財顧問收入",
        "insurance commission",
        "insurance agent income", "insurance salary"
    ]

    private static let insuranceCategoryKeywords =
        insuranceExpenseKeywords + insuranceIncomeKeywords
        + insuranceBrandKeywords

    /// 英文保險關鍵字要成個字對上，唔可以子字串亂中：
    /// 「campaign」唔係 AIG、「available」唔係 AIA。中文
    /// 關鍵字冇字界概念，照舊用 contains。
    private static func containsInsuranceKeyword(
        _ text: String, _ keywords: [String]
    ) -> Bool {
        keywords.contains { keyword in
            guard keyword.allSatisfy({ $0.isASCII }) else {
                return text.contains(keyword)
            }
            var searchRange = text.startIndex ..< text.endIndex
            while let range = text.range(
                of: keyword, range: searchRange) {
                // CI355：英文品牌緊貼中文（Sephora回贈／
                // Netflix退款）都算字界——中文唔係英文字
                // 母，唔可以因為 isLetter 就判唔中；campaign
                // 入面嘅 aig 前後係英文字母照舊唔中。
                let beforeOK = range.lowerBound == text.startIndex
                    || !(text[text.index(
                        before: range.lowerBound)].isASCII
                        && text[text.index(
                            before: range.lowerBound)].isLetter)
                let afterOK = range.upperBound == text.endIndex
                    || !(text[range.upperBound].isASCII
                        && text[range.upperBound].isLetter)
                if beforeOK && afterOK { return true }
                if range.upperBound >= text.endIndex { break }
                searchRange = range.upperBound ..< text.endIndex
            }
            return false
        }
    }

    /// Round40：保險訊息方向種類。開支同賠償／退款一
    /// 律按性質分類（見 insuranceCategory）。
    private enum InsuranceKind {
        case expense, income
    }

    /// 判斷訊息係邊種保險交易，唔係回 nil。企喺投保
    /// 人角度：保費／續保／品牌名裸簡寫係俾出去嘅錢；
    /// 賠償／理賠／退款／退保滿期紅利跟返性質分類。
    /// 強積金（宏利強積金）、年金派發／退休金（退休收
    /// 入）、投資買賣（宏利基金認購，冇保險名詞嗰陣）、
    /// 保險課程／保險津貼（教育／薪金）、工傷賠償（冇
    /// 保險字眼嗰陣）、保單貸款、平安紙／平安鐘、捐
    /// 款、信用卡還款、保險代理佣金（薪金）全部唔入。
    /// 商戶名優先：惠康買保險書照跟商戶表（跟
    /// Round18–39 慣例）。次序重要：實付保費複合詞贏
    /// 賠償收入詞；賠償／退款複合詞贏裸「保險／保費」
    /// 支出詞。保險公司收到保費入賬係供應商收入，冇
    /// 付款字眼嗰陣判做收入，分類嗰陣 allowSupplierIncome
    /// 照跟性質。
    private static func insuranceKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> InsuranceKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "donation", "donate",
                               // CI355：保險中介人考試係教育，
                               // 唔俾「保險」搶做家居。
                               "保險中介人考試", "保險考試",
                               "中介人考試",
                               "保險課程", "保險學位",
                               "保險文憑", "保險教科書",
                               "保險雜誌", "保險書",
                               "保險津貼", "醫療保險津貼",
                               "強積金", "積金易",
                               "年金派發", "每月年金",
                               "退休金", "長俸",
                               "平安紙", "平安鐘",
                               "保單貸款", "policy loan"]
                       + insuranceSalaryKeywords)
            || containsInsuranceKeyword(lower, ["mpf"]) {
            return nil
        }
        if (lower.contains("工傷賠償")
            || lower.contains("僱員補償賠償")),
           !containsAny(lower, ["保險", "理賠", "保險公司"]) {
            return nil
        }
        // 品牌名＋投資買賣（宏利基金認購／友邦股息）係
        // 投資，唔係保險；有保險名詞（保單派息／投連險）
        // 先照保險判。
        if investmentKind(in: lower) != nil,
           !containsInsuranceKeyword(lower, [
               "保險", "保費", "保單", "壽險", "醫保",
               "危疾", "退保", "理賠", "索償", "投連險",
               "vhis", "qdap", "insurance", "ilas"]) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, insuranceCategoryKeywords) {
            return nil
        }
        // 實付先判只認明確保費複合詞，唔認裸「保險／品
        // 牌」——賠償／退款複合詞要贏，唔俾裸詞＋已付款
        // 搶做支出（跟 Round37–39 修法一致）。
        if containsInsuranceKeyword(lower, [
               "保費", "保險費", "續保費", "人壽保險",
               "醫療保險", "家居保險", "旅遊保險",
               "意外保險", "車保", "寵物保險",
               "insurance premium"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, insuranceIncomeKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, insuranceExpenseKeywords
                + insuranceBrandKeywords) {
            // 保險公司收到保費入賬係供應商收入，唔係投
            // 保人俾出去嘅支出；有付款／自動轉賬字眼先
            // 當支出。裸「入賬／入帳／到賬」都係供應商
            // 收入（跟 Round38–39 一致）；回 .income 而
            // 唔係 nil——nil 嗰陣 parse 方向距離打和會俾
            // 已知消費商戶拗返做支出。
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳", "到账",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round40：保險分類按性質分——年金 QDAP／退休保
    /// 險其他（跟 Round28）、車保交通、寵物雜費、移民
    /// 雜費、學生教育、婚禮社交、醫療危疾自願醫保醫
    /// 療，其餘一般／人壽／儲蓄／投連／旅遊／意外／責
    /// 任／勞工／家居火險按揭一律家居水電（跟一般保險
    /// 既有慣例）。第三者責任保險係責任保險（家居），
    /// 唔係車保第三者保險（交通），要排喺車保之前判。
    private static func insuranceCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard insuranceKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(lower, [
            "qdap", "延期年金", "年金保費", "退休保險",
            "扣稅年金", "合資格延期年金"]) {
            return .other
        }
        if containsAny(lower, ["第三者責任", "公眾責任",
                               "專業責任", "董事責任"]) {
            return .home
        }
        if containsInsuranceKeyword(lower, [
            "車保", "汽車保險", "車輛保險", "私家車保險",
            "第三者保險", "motor insurance",
            "car insurance"]) {
            return .transport
        }
        if containsInsuranceKeyword(lower, [
            "寵物保險", "pet insurance", "移民保險"]) {
            return .misc
        }
        if containsInsuranceKeyword(lower, [
            "學校保險", "學生保險", "學童保險",
            "教育保險", "school insurance",
            "student insurance"]) {
            return .education
        }
        if containsInsuranceKeyword(lower, [
            "婚禮保險", "結婚保險", "wedding insurance"]) {
            return .social
        }
        if containsInsuranceKeyword(lower, [
            "醫療保險", "住院保險", "危疾保險",
            "自願醫保", "癌症保險", "心臟病保險",
            "中風保險", "傷殘保險", "收入保障保險",
            "入息保障保險", "長期護理保險",
            "生育保險", "孕婦保險", "嬰兒醫療保險",
            "兒童醫療保險", "團體醫療保險",
            "醫療賠償", "住院賠償", "危疾賠償",
            "醫保", "危疾", "vhis",
            // 保柏／藍十字／信諾係醫療保險品牌，裸品牌
            // 名都歸醫療，唔歸一般家居保險。
            "保柏", "藍十字", "信諾",
            "bupa", "blue cross", "cigna",
            "medical insurance", "health insurance",
            "hospital insurance",
            "critical illness"]) {
            return .medical
        }
        return .home
    }


    /// Round41：香港健身品牌（Pure Fitness／Pure Yoga／
    /// 舒適堡 Physical Fitness／Anytime Fitness／24/7
    /// Fitness／GO24／Fitness First／F45／CrossFit／Snap
    /// Fitness）。以前得舒適堡／go24／fitness／gym 泛稱：
    /// 裸「Pure Yoga HKD 800」未知商戶＋其他＋轉賬待確
    /// 認，英文品牌都抽唔到商戶。唔用裸 pure／physical：
    /// pure 係英文形容詞、physical therapy 係物理治療
    /// （醫療），只認品牌複合名；英文關鍵字用字界判斷
    /// （containsInsuranceKeyword），f45 唔會子字串亂中。
    private static let fitnessBrandKeywords = [
        "舒適堡", "pure fitness", "pure yoga",
        "physical fitness", "anytime fitness",
        "24/7 fitness", "go24 fitness", "go24",
        "fitness first", "f45 training", "f45",
        "crossfit", "snap fitness", "efx24",
        "myfitness", "fitness centre", "fitness center",
        "yoga studio", "pilates studio"
    ]

    /// Round41：健身／運動開支用詞（健身中心月費年費會
    /// 籍入會費、瑜伽普拉提堂費、私人教練、康文署
    /// SmartPLAY 場地租用游泳池羽毛球網球壁球、馬拉松
    /// 越野跑賽事報名、攀石泰拳跆拳道劍擊高爾夫保齡
    /// 桌球溜冰），唔開新分類，一律歸「娛樂」（跟既有
    /// 健身中心／體育館慣例）。以前瑜伽／普拉提／康文
    /// 署／場地租用／馬拉松報名全 repo 零命中，跌做其
    /// 他＋轉賬待確認。裸「健身／瑜伽」入表但用品複合
    /// 詞排先判購物（見 fitnessCategory），唔會搶走健
    /// 身用品店；裸「運動／體育／場地／比賽」唔入表——
    /// 運動鞋係購物、體育服係校服、場地租用要配運動複
    /// 合詞、比賽獎金係收入，只認明確複合詞。
    private static let fitnessEntertainmentKeywords = [
        "健身開支", "健身支出", "健身費用", "健身費",
        "健身中心", "健身室", "健身會所", "健身房",
        "健身月費", "健身年費", "健身會籍", "健身入會費",
        "健身堂費", "健身堂", "健身試堂", "健身登記費",
        "健身按金", "健身預繳", "健身計劃", "健身套票",
        "會籍月費", "會籍年費", "會籍費", "入會費",
        "瑜伽堂費", "瑜伽堂", "瑜伽月費", "瑜伽年費",
        "瑜伽課程費", "瑜伽試堂", "瑜珈堂", "瑜伽",
        "瑜珈", "普拉提堂費", "普拉提堂", "普拉提月費",
        "普拉提課程費", "普拉提", "私人教練費",
        "私人教練堂", "私人教練", "健身教練費",
        "健身教練堂", "瑜伽導師費", "教練堂費",
        "教練費", "pt堂費", "pt堂", "康文署",
        "smartplay", "康體通", "體育館", "運動場租用",
        "運動場地租用", "場地租用費", "羽毛球場租用",
        "羽毛球場", "網球場租用", "網球場", "壁球場",
        "乒乓球枱", "乒乓球場", "籃球場租用", "籃球場租",
        "足球場租用", "足球場租", "游泳池入場費",
        "游泳池門票", "泳池入場費", "泳池門票",
        "游泳入場費", "公眾游泳池", "馬拉松報名費",
        "馬拉松報名", "渣打馬拉松", "渣馬報名",
        "越野跑報名", "三項鐵人報名", "跑步比賽報名",
        "賽事報名費", "比賽報名費", "攀石場", "攀石堂",
        "抱石場", "泰拳堂", "泰拳館", "拳擊館",
        "拳擊堂", "跆拳道堂", "空手道堂", "柔道堂",
        "劍擊堂", "劍擊館", "高爾夫球場", "高爾夫球費",
        "哥爾夫球場", "保齡球場", "保齡球費", "桌球室",
        "桌球費", "溜冰場", "溜冰費", "滑雪票",
        "運動開支", "運動支出", "運動費用", "運動費",
        "健身", "yoga", "pilates", "personal trainer",
        "personal training", "gym membership",
        "gym fee", "fitness membership", "fitness fee",
        "fitness class", "yoga class", "pilates class",
        "lcsd", "smartplay booking", "court booking",
        "badminton court", "tennis court",
        "squash court", "swimming pool entry",
        "marathon entry", "race entry fee",
        "bouldering", "muay thai", "taekwondo",
        "karate", "judo", "fencing", "golf fee",
        "bowling", "snooker", "ice skating",
        "fitness", "gym"
    ]

    /// Round41：健身／運動用品係購物，唔係娛樂——瑜伽
    /// 墊／啞鈴／蛋白粉／運動鞋以前靠迪卡儂／Nike 商戶
    /// 名先歸購物，裸簡寫「瑜伽墊 HKD 199」俾「瑜伽」
    /// 判做娛樂。fitnessCategory 排喺娛樂之前判。
    private static let fitnessShoppingKeywords = [
        "健身用品", "運動用品", "體育用品", "瑜伽用品",
        "瑜伽墊", "瑜珈墊", "啞鈴", "槓鈴", "壺鈴",
        "蛋白粉", "乳清蛋白", "健身器材", "運動器材",
        "跑步機", "運動鞋", "跑鞋", "健身手套",
        "彈力帶", "阻力帶", "健身服", "運動服",
        "瑜伽服", "泳衣", "泳鏡", "羽毛球拍", "網球拍",
        "乒乓球拍", "壁球拍", "單車頭盔", "運動手錶",
        "yoga mat", "dumbbell", "kettlebell",
        "whey protein", "protein powder",
        "running shoes", "gym equipment",
        "fitness equipment", "sportswear"
    ]

    /// Round41：健身教練／瑜伽導師認證課程係教育開支，
    /// 唔係自己做運動嘅娛樂；兒童游泳班／足球班等興趣
    /// 班喺 fitnessKind 排除，照跟學校／教育慣例。
    private static let fitnessEducationKeywords = [
        "健身教練課程", "私人教練課程", "瑜伽導師課程",
        "瑜伽教練課程", "普拉提導師課程", "教練認證課程",
        "健身證書課程", "運動教練課程", "運動課程費",
        "fitness instructor course",
        "yoga teacher training",
        "personal trainer course"
    ]

    /// Round41：運動治療／運動復康係醫療，唔係娛樂；
    /// 物理治療本身已歸醫療，呢度補運動複合詞，唔俾
    /// 「運動」字眼判做健身娛樂。
    private static let fitnessMedicalKeywords = [
        "運動治療", "運動復康", "運動康復",
        "運動醫學", "sports therapy",
        "sports rehabilitation", "sports medicine"
    ]

    /// Round41：健身會籍／堂費／場地／賽事報名退款係收
    /// 入，跟返開支分類「娛樂」，唔當薪金。裸「退款」
    /// 唔入呢度，只認健身複合詞；以前「健身月費退款
    /// HKD 480」靠入賬字眼先判收入，裸簡寫變轉賬待確認。
    private static let fitnessIncomeKeywords = [
        "健身退款", "健身費退款", "健身月費退款",
        "健身年費退款", "健身會籍退款", "會籍退款",
        "會費退款", "入會費退款", "健身按金退回",
        "健身按金退款", "瑜伽退款", "瑜伽堂退款",
        "瑜伽月費退款", "普拉提退款", "私人教練退款",
        "教練費退款", "場地租用退款", "羽毛球場退款",
        "網球場退款", "馬拉松報名退款", "賽事報名退款",
        "比賽報名退款", "康文署退款",
        // Round42 compile sweep 修 Round41：「退回」寫
        // 法以前只有按金認到，健身月費退回／會籍退回俾
        // fitnessKind 判做支出商戶（跟 Round41 保險退
        // 回修法一致）。
        "健身退回", "健身費退回", "健身月費退回",
        "健身年費退回", "健身會籍退回", "會籍退回",
        "會費退回", "入會費退回", "瑜伽退回",
        "瑜伽堂退回", "瑜伽月費退回", "普拉提退回",
        "私人教練退回", "教練費退回", "場地租用退回",
        "羽毛球場退回", "網球場退回",
        "馬拉松報名退回", "賽事報名退回",
        "比賽報名退回", "康文署退回",
        "gym refund", "fitness refund",
        "yoga refund", "membership refund",
        "court booking refund", "marathon entry refund"
    ]

    /// Round41：健身教練／瑜伽導師收入同健身津貼係收
    /// 入，歸「薪金」，唔係自己俾嘅教練費；fitnessKind
    /// 排除，classify／isKnownExpenseMerchant 另外認返
    /// 薪金。教練費（俾教練嘅費）唔入呢度，照娛樂開支。
    private static let fitnessSalaryKeywords = [
        "健身教練收入", "私人教練收入", "瑜伽導師收入",
        "瑜伽教練收入", "普拉提導師收入", "教練收入",
        "教練佣金", "健身佣金", "健身室薪金",
        "健身中心薪金", "健身津貼", "運動津貼",
        // Round42 compile sweep 修 Round41：健身工資／
        // 健身收入／教練工資以前俾裸「健身」判做娛樂支
        // 出商戶，唔係薪金收入。
        "健身工資", "健身收入", "教練工資",
        "教練薪金", "瑜伽導師工資",
        "體育津貼", "fitness instructor income",
        "personal trainer income", "yoga instructor income",
        "gym salary", "fitness allowance"
    ]

    private static let fitnessExpenseKeywords =
        fitnessBrandKeywords + fitnessEntertainmentKeywords
        + fitnessShoppingKeywords + fitnessEducationKeywords
        + fitnessMedicalKeywords

    private static let fitnessCategoryKeywords =
        fitnessExpenseKeywords + fitnessIncomeKeywords

    /// Round41：健身訊息方向種類。開支同退款一律按性
    /// 質分類（見 fitnessCategory）。
    private enum FitnessKind {
        case expense, income
    }

    /// 判斷訊息係邊種健身交易，唔係回 nil。企喺消費者
    /// 角度：月費／堂費／場地租用／品牌名裸簡寫係俾出
    /// 去嘅錢；退款跟返娛樂。健身保險（保險家居）、兒
    /// 童興趣班同學校體育（教育）、物理治療（醫療，運
    /// 動治療除外照醫療分類）、健身津貼同教練收入（薪
    /// 金）、健身書、捐款、信用卡還款全部唔入。商戶名
    /// 優先：惠康／迪卡儂買瑜伽墊照跟商戶表（跟
    /// Round18–40 慣例）。次序重要：實付複合詞贏退款
    /// 收入詞；退款複合詞贏裸「健身／瑜伽」支出詞。健
    /// 身中心收到月費入賬係供應商收入，冇付款字眼嗰陣
    /// 判做收入，分類嗰陣 allowSupplierIncome 照跟性質。
    private static func fitnessKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> FitnessKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "donation", "donate",
                               "健身保險", "運動保險", "保險",
                               "保費", "健身書", "瑜伽書",
                               "健身雜誌", "運動雜誌",
                               "游泳班", "足球班", "籃球班",
                               "羽毛球班", "網球班", "跆拳道班",
                               "空手道班", "體操班", "溜冰班",
                               "舞蹈班", "芭蕾舞班", "學校體育",
                               // Round42 sweep：兒童瑜伽
                               // ／健身／攀石班係興趣班教
                               // 育，唔係成人健身娛樂。
                               "兒童瑜伽", "兒童健身",
                               "兒童普拉提", "兒童攀石",
                               "兒童泰拳", "兒童劍擊",
                               "小朋友瑜伽", "青少年健身",
                               "青少年瑜伽",
                               "校隊", "陸運會", "水運會",
                               // CI355：家教會／同學會／校友會／
                               // 工會會費退款唔係健身會費（教育／
                               // 社交），唔俾裸「會費退款」搶走。
                               "家教會", "同學會", "校友會",
                               "工會會費", "社團會費", "宗親會",
                               "持續進修基金", "物理治療",
                               "physical therapy"]
                       + fitnessSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite",
                               "迪卡儂", "decathlon", "nike", "adidas",
                               "gigasports", "sportshouse", "運動家",
                               "馬拉松體育"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, fitnessCategoryKeywords) {
            return nil
        }
        // 實付先判只認明確月費／堂費複合詞，唔認裸「健
        // 身／品牌」——退款複合詞要贏，唔俾裸詞＋已付款
        // 搶做支出（跟 Round37–40 修法一致）。
        if containsInsuranceKeyword(lower, [
               "健身月費", "健身年費", "瑜伽堂費",
               "普拉提堂費", "私人教練費", "場地租用費",
               "馬拉松報名費", "gym membership"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, fitnessIncomeKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, fitnessExpenseKeywords) {
            // 健身中心收到月費入賬係供應商收入，唔係消
            // 費者俾出去嘅支出；有付款／自動轉賬字眼先
            // 當支出。裸「入賬／入帳／到賬」都係供應商
            // 收入（跟 Round38–40 一致）；回 .income 而
            // 唔係 nil——nil 嗰陣 parse 方向距離打和會俾
            // 已知消費商戶拗返做支出。
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round41：健身分類按性質分——運動治療醫療、教練
    /// 認證課程教育、用品購物，其餘健身／瑜伽／普拉
    /// 提／私人教練／康文署場地／賽事報名一律娛樂（跟
    /// 健身中心／體育館既有慣例）。商戶名本身係健身品
    /// 牌／中心嗰陣，訊息順帶提瑜伽墊都照娛樂，唔俾用
    /// 品字眼搶走；商戶名係用品先歸購物。
    private static func fitnessCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard fitnessKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, fitnessMedicalKeywords) {
            return .medical
        }
        if containsInsuranceKeyword(
            lower, fitnessEducationKeywords) {
            return .education
        }
        if containsInsuranceKeyword(
               merchantLower,
               fitnessBrandKeywords
                   + fitnessEntertainmentKeywords),
           !containsInsuranceKeyword(
               merchantLower, fitnessShoppingKeywords) {
            return .entertainment
        }
        if containsInsuranceKeyword(
            lower, fitnessShoppingKeywords) {
            return .shopping
        }
        return .entertainment
    }

/// Round42：香港興趣品牌／零售商戶（通利琴行 Tom
    /// Lee／柏斯琴行 Parsons Music／毅成戶外 RC
    /// Outfitters／探險家 Protrek／萬成攝影）。以前全
    /// repo 零命中：裸「通利琴行 HKD 3,800」未知商戶＋
    /// 其他＋轉賬待確認。琴行／戶外店／攝影店係零售，
    /// 分類歸購物（見 hobbyCategory），唔係娛樂活動。
    private static let hobbyBrandKeywords = [
        "通利琴行", "柏斯琴行", "tom lee music",
        "parsons music", "毅成戶外", "rc outfitters",
        "protrek", "探險家戶外", "萬成攝影",
        "大華攝影器材", "樂器行", "琴行"
    ]

    /// Round42：成人興趣活動開支（興趣堂／陶藝花藝烹飪
    /// 烘焙咖啡拉花品酒工作坊、鋼琴結他小提琴音樂堂、
    /// 繪畫書法舞蹈堂、圍棋棋藝會費、攝影模型手作編織
    /// 木工園藝工作坊、露營營地行山團釣魚船潛水衝浪滑
    /// 板體驗、密室逃脫劇本殺桌遊 cafe 夾公仔、博物館
    /// 展覽文化中心演奏會門票），唔開新分類，一律歸
    /// 「娛樂」。以前陶藝／花藝／烹飪／烘焙／露營／行
    /// 山／桌遊／劇本殺／博物館門票全 repo 零命中，跌
    /// 做其他＋轉賬待確認。兒童興趣班（鋼琴班／畫班／
    /// 舞蹈班／興趣班）照舊教育，喺 hobbyKind 排除；
    /// 裸「興趣／音樂／舞蹈／咖啡／單車」唔入表——興趣
    /// 班教育、咖啡餐飲、電單車交通，只認活動複合詞。
    private static let hobbyEntertainmentKeywords = [
        "興趣開支", "興趣支出", "興趣費用", "興趣費",
        "興趣堂費", "興趣堂", "工作坊費", "工作坊",
        "陶藝工作坊", "陶藝堂", "拉坯堂", "拉坯工作坊",
        "花藝工作坊", "花藝堂", "插花堂", "插花工作坊",
        "烹飪工作坊", "烹飪堂", "烘焙工作坊", "烘焙堂",
        "咖啡拉花堂", "拉花堂", "手沖咖啡堂",
        "品酒會", "品酒堂", "鋼琴堂費", "鋼琴堂",
        "教琴費", "結他堂費", "結他堂", "吉他堂",
        "小提琴堂", "音樂堂費", "音樂堂",
        "畫畫工作坊", "繪畫工作坊", "素描堂",
        "水彩堂", "油畫堂", "書法堂",
        "舞蹈堂費", "舞蹈堂", "芭蕾舞堂", "街舞堂",
        "圍棋會費", "棋藝會費", "象棋會費",
        "攝影工作坊", "攝影堂", "模型工作坊",
        "手作工作坊", "手作堂", "編織堂",
        "木工工作坊", "園藝工作坊",
        "露營營地費", "營地費", "露營費",
        "行山團費", "行山團", "登山團費",
        "釣魚船費", "釣魚團費", "出海釣魚",
        "潛水體驗", "體驗潛水", "潛水團費",
        "衝浪堂", "衝浪體驗", "滑板堂",
        "密室逃脫", "劇本殺", "桌遊cafe", "桌遊店",
        "夾公仔", "博物館門票", "博物館入場費",
        "展覽門票", "藝術館門票", "文化中心門票",
        "演奏會門票", "音樂會門票", "演唱會門票",
        "話劇門票", "舞台劇門票", "興趣登記費",
        "hobby class", "hobby workshop", "workshop fee",
        "pottery workshop", "floral workshop",
        "cooking workshop", "baking workshop",
        "piano lesson", "guitar lesson", "violin lesson",
        "dance lesson", "calligraphy class",
        "photography workshop", "escape room",
        "board game cafe", "museum ticket",
        "exhibition ticket", "concert ticket",
        "camping fee", "campsite fee", "fishing trip",
        "diving experience", "surf lesson", "glamping"
    ]

    /// Round42：興趣用品／器材係購物，唔係娛樂——樂器
    /// （鋼琴結他小提琴）／相機鏡頭／模型高達／釣具／
    /// 露營行山用品／畫具／陶泥／毛冷／盆栽園藝／黑膠
    /// 唱片音響耳機／卡牌收藏／單車滑板衝浪潛水用品以
    /// 前大半零命中，裸簡寫「結他 HKD 2,800」「帳篷
    /// HKD 1,200」跌做其他。hobbyCategory 排喺娛樂之
    /// 前判（商戶名係活動先歸娛樂）。
    private static let hobbyShoppingKeywords = [
        "興趣用品", "樂器", "鋼琴", "電子琴",
        "結他", "吉他", "小提琴", "大提琴",
        "長笛", "薩克斯", "鼓棍", "琴譜", "樂譜",
        "相機", "鏡頭", "三腳架", "攝影器材",
        "菲林", "即影即有相紙", "模型用品", "模型油",
        "高達模型", "釣魚用品", "釣具", "魚竿", "魚餌",
        "露營用品", "帳篷", "睡袋", "露營燈",
        "行山用品", "行山鞋", "登山鞋", "行山杖",
        "畫具", "顏料", "畫紙", "素描簿",
        "陶藝用品", "陶泥", "毛冷", "編織用品",
        "刺繡用品", "盆栽", "園藝用品", "花盆",
        "黑膠唱片", "唱片", "音響器材", "耳機",
        "收藏卡", "卡牌", "郵票收藏", "錢幣收藏",
        "單車用品", "滑板", "衝浪板", "潛水用品",
        "潛水鏡", "桌遊", "模型",
        "musical instrument", "piano", "guitar",
        "violin", "camera lens", "tripod",
        "fishing rod", "camping gear", "tent",
        "hiking shoes", "vinyl record", "headphones",
        "board game", "model kit"
    ]

    /// Round42：興趣導師／認證課程係教育開支，唔係自
    /// 己玩嘅娛樂；兒童興趣班喺 hobbyKind 排除，照跟
    /// 學校／教育慣例。
    private static let hobbyEducationKeywords = [
        "鋼琴導師課程", "音樂導師課程", "樂理課程",
        "陶藝證書課程", "花藝證書課程", "品酒課程",
        "咖啡師課程", "拉花課程", "潛水證書課程",
        "舞蹈導師課程", "攝影證書課程", "wset",
        "padi課程", "piano teacher course",
        "wine course", "barista course",
        "diving certification course"
    ]

    /// Round42：工作坊／興趣堂／營地／門票退款同退回
    /// 係收入，跟返開支分類「娛樂」，唔當薪金。裸「退
    /// 款」唔入呢度，只認興趣複合詞；以前「工作坊退款
    /// HKD 680」靠入賬字眼先判收入，裸簡寫變轉賬待確
    /// 認。
    private static let hobbyIncomeKeywords = [
        "興趣退款", "興趣費退款", "興趣堂退款",
        "興趣堂費退款", "工作坊退款", "工作坊退回",
        "陶藝工作坊退款", "花藝工作坊退款",
        "烹飪工作坊退款", "烘焙工作坊退款",
        "鋼琴堂退款", "鋼琴堂退回", "結他堂退款",
        "舞蹈堂退款", "畫畫工作坊退款",
        "露營退款", "營地退款", "營地費退款",
        "營地費退回", "博物館門票退款",
        "展覽門票退款", "門票退款", "門票退回",
        "密室逃脫退款", "劇本殺退款",
        "潛水體驗退款", "釣魚船費退款",
        "workshop refund", "hobby refund",
        "piano lesson refund", "camping refund",
        "museum ticket refund", "concert ticket refund"
    ]

    /// Round42：興趣導師收入同興趣津貼係收入，歸「薪
    /// 金」，唔係自己俾嘅堂費；hobbyKind 排除，
    /// classify／isKnownExpenseMerchant 另外認返薪金。
    /// 手作收入照舊副業薪金，唔入呢度重複。
    private static let hobbySalaryKeywords = [
        "興趣導師收入", "鋼琴老師收入", "教琴收入",
        "結他老師收入", "舞蹈導師收入",
        "陶藝導師收入", "音樂導師收入",
        "畫畫老師收入", "工作坊收入",
        "興趣班導師收入", "興趣津貼",
        "piano teacher income", "hobby instructor income",
        "workshop income", "hobby allowance"
    ]

    private static let hobbyExpenseKeywords =
        hobbyBrandKeywords + hobbyEntertainmentKeywords
        + hobbyShoppingKeywords + hobbyEducationKeywords

    private static let hobbyCategoryKeywords =
        hobbyExpenseKeywords + hobbyIncomeKeywords

    /// Round42：興趣訊息方向種類。開支同退款一律按性
    /// 質分類（見 hobbyCategory）。
    private enum HobbyKind {
        case expense, income
    }

    /// 判斷訊息係邊種興趣交易，唔係回 nil。企喺消費者
    /// 角度：工作坊／堂費／營地費／門票／品牌名裸簡寫
    /// 係俾出去嘅錢；退款跟返娛樂。兒童興趣班同學校考
    /// 試（教育）、婚禮攝影（社交）、手作收入材料（副
    /// 業）、咖啡店（餐飲）、電單車（交通）、釣魚詐騙
    /// 訊息、AI 模型、裝修木工、保險、捐款、信用卡還
    /// 款全部唔入。商戶名優先：惠康／迪卡儂買帳篷照跟
    /// 商戶表（跟 Round18–41 慣例）。次序重要：實付複
    /// 合詞贏退款收入詞；退款複合詞贏裸活動支出詞。工
    /// 作坊收到堂費入賬係供應商收入，冇付款字眼嗰陣判
    /// 做收入，分類嗰陣 allowSupplierIncome 照跟性質。
    private static func hobbyKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> HobbyKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "donation", "donate",
                               "興趣保險", "樂器保險", "保險",
                               "保費", "興趣班", "鋼琴班",
                               "音樂班", "畫班", "舞蹈班",
                               "芭蕾舞班", "棋藝班", "書法班",
                               "圍棋班", "象棋班", "結他班",
                               "戲劇班", "唱歌班", "游泳班",
                               "學校", "學費", "鋼琴考試",
                               "樂理考試", "abrsm",
                               "婚禮攝影", "婚紗攝影",
                               "手作收入", "手作材料",
                               // GH347：出租相機／器材收入係
                               // Round32 副業薪金，唔俾相機
                               // 興趣用品字眼搶做購物（興趣
                               // 預檢行先過副業預檢）。
                               "出租相機收入", "出租器材收入",
                               "咖啡店", "星巴克", "starbucks",
                               "電單車", "釣魚訊息",
                               "釣魚網站", "釣魚連結",
                               "ai模型", "語言模型",
                               "裝修", "持續進修基金"]
                       + hobbySalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "屈臣氏", "萬寧",
                               "莎莎", "ikea", "宜家", "淘寶", "amazon",
                               "豐澤", "hktvmall", "實惠", "pricerite",
                               "迪卡儂", "decathlon"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, hobbyCategoryKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "工作坊費", "興趣堂費", "鋼琴堂費",
               "營地費", "博物館門票", "workshop fee"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, hobbyIncomeKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, hobbyExpenseKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round42：興趣分類按性質分——導師認證課程教育、
    /// 用品器材同琴行戶外攝影零售品牌購物，其餘工作坊
    /// 堂費營地門票體驗一律娛樂。商戶名本身係活動（鋼
    /// 琴堂／陶藝工作坊）嗰陣，訊息順帶提用品都照娛
    /// 樂，唔俾用品字眼搶走；商戶名係用品先歸購物。
    private static func hobbyCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard hobbyKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, hobbyEducationKeywords) {
            return .education
        }
        if containsInsuranceKeyword(
               merchantLower, hobbyEntertainmentKeywords) {
            return .entertainment
        }
        // CI355：未知商戶「鋼琴堂 HKD 450」全文有堂費
        // 複合詞就係娛樂，唔俾裸「鋼琴」用品字眼搶做
        // 購物；琴行品牌商戶買樂器照購物（下面品牌判）。
        if containsInsuranceKeyword(
               lower, hobbyEntertainmentKeywords),
           !containsInsuranceKeyword(
               merchantLower, hobbyBrandKeywords) {
            return .entertainment
        }
        if containsInsuranceKeyword(
            lower, hobbyShoppingKeywords)
            || containsInsuranceKeyword(
                merchantLower, hobbyBrandKeywords) {
            return .shopping
        }
        return .entertainment
    }

    /// Round43：香港餐飲品牌／連鎖（太興敏華茶餐廳、
    /// 利苑富臨稻香潮庭鴻星酒家、蓮香樓陸羽茶室、添
    /// 好運一點心點點心鼎泰豐莆田小南國上海姥姥、十
    /// 二味傷心酸辣粉星林居、榮少喇沙亞參雞飯蘇媽蘇
    /// 媽錦麗、韓珍新麻蒲濟州燒肉食堂、安平燒肉上村
    /// 牧場敘敘苑牛繁牛陣牛氣牛太溫野菜、大滾友滾得
    /// 棧小龍坎方叔叔呷哺呷哺快樂小羊撈王巴奴、四季
    /// 椰林一品雞煲、麥文記劉森記永華坤記好旺角權記
    /// 英記麵家、甘牌一樂棋子榕哥燒鵝榮華燒臘、龍門
    /// 紅茶雪山金華旺記牛奶龍城華星冰室、澳洲義順牛
    /// 奶公司、許留山鮮芋仙佳佳地茂館松記甜姨姨聰嫂
    /// 杏甜品、霸王茶姬蜜雪冰城茶百道古茗茉莉奶白、
    /// 食其家松屋胡椒廚房摩斯漢堡快樂蜂必勝客達美樂
    /// 棒約翰芝樂坊）。以前太興／敏華／添好運／鼎泰
    /// 豐／利苑／稻香全 repo 零命中，裸「太興 HKD
    /// 68」未知商戶＋其他＋轉賬待確認。外賣平台品牌
    /// （Foodpanda／Deliveroo／KeeTa）唔入呢度：平台
    /// 抽佣／車手收入要跟自由工作慣例，唔俾餐飲預檢
    /// 搶走，平台消費靠商戶表餐飲行認。
    private static let diningBrandKeywords = [
        // 既有核心品牌一齊入表：商戶名係品牌嗰陣買用品
        // （星巴克買咖啡豆）照歸餐飲，唔俾用品字眼搶走。
        "麥當勞", "大家樂", "大快活", "吉野家", "美心",
        "譚仔", "一蘭", "元氣壽司", "爭鮮", "星巴克",
        "肯德基", "翠華", "蘭芳園", "華嫂", "薩莉亞",
        "鏞記", "再興", "壽司郎", "千兩", "炑八",
        "牛角", "牛大人", "海底撈", "貢茶", "喜茶",
        "天仁茗茶", "吃茶三千",
        "mcdonald", "kfc", "starbucks",
        "pacific coffee", "cafe de coral", "fairwood",
        "maxims", "tamjai", "yoshinoya", "tsui wah",
        "sushiro", "sen-ryo", "gyu-kaku", "haidilao",
        "gong cha", "heytea", "arabica", "blue bottle",
        "太興", "敏華", "龍皇酒家", "利苑", "富臨",
        "稻香", "潮庭", "鴻星", "迎囍", "倫敦大酒樓",
        "蓮香樓", "陸羽茶室", "添好運", "一點心",
        "點點心", "鼎泰豐", "莆田", "小南國",
        "上海姥姥", "南翔饅頭店", "十二味",
        "傷心酸辣粉", "星林居", "榮少喇沙",
        "亞參雞飯", "蘇媽蘇媽", "錦麗", "韓珍",
        "新麻蒲", "濟州燒肉食堂", "安平燒肉",
        "上村牧場", "敘敘苑", "叙叙苑", "牛繁",
        "牛陣", "牛氣", "牛太", "溫野菜", "大滾友",
        "滾得棧", "小龍坎", "方叔叔", "呷哺呷哺",
        "快樂小羊", "撈王", "巴奴", "四季椰林",
        "一品雞煲", "麥文記", "劉森記", "永華麵家",
        "坤記竹昇麵", "好旺角麵家", "權記雲吞麵",
        "英記麵家", "甘牌燒鵝", "一樂燒鵝",
        "棋子燒鵝", "榕哥陳皮燒鵝", "榮華燒臘",
        "龍門冰室", "紅茶冰室", "雪山冰廳",
        "金華冰廳", "旺記冰室", "牛奶冰室",
        "龍城冰室", "華星冰室", "澳洲牛奶公司",
        "義順牛奶公司", "許留山", "鮮芋仙",
        "佳佳甜品", "地茂館", "松記糖水", "甜姨姨",
        "聰嫂", "杏甜品", "霸王茶姬", "蜜雪冰城",
        "茶百道", "古茗", "茉莉奶白", "食其家",
        "松屋", "胡椒廚房", "摩斯漢堡", "快樂蜂",
        "必勝客", "達美樂", "棒約翰", "芝樂坊",
        "翡翠拉麵小籠包", "樂天皇朝", "珍寶海鮮舫",
        "tai hing", "men wah", "lei garden",
        "tao heung", "tim ho wan", "din tai fung",
        "putien", "crystal jade", "paradise dynasty",
        "sukiya", "matsuya", "pepper lunch",
        "mos burger", "five guys", "shake shack",
        "jollibee", "popeyes", "pizza hut", "domino",
        "outback", "cheesecake factory", "luckin",
        "mixue", "chagee", "burger king",
        "krispy kreme", "baskin robbins",
        "haagen dazs", "godiva", "paul lafayet"
    ]

    /// Round43：香港餐飲開支泛稱／菜式／餐種（餐飲飲
    /// 食外食開支、餐費伙食費飯錢、早午晚餐下午茶宵
    /// 夜、早茶飲茶點心、大排檔茶樓酒家菜館小炒私房
    /// 菜廚師發辦、自助餐放題、粵潮客順德川湘上海北
    /// 京泰越韓日西法意印度菜素食齋菜、鐵板燒壽喜燒
    /// 天婦羅烏冬刀削麵餃子小籠包生煎包湯包雲吞麵牛
    /// 腩麵魚蛋燒賣腸粉蘿蔔糕菠蘿包蛋撻老婆餅、糖水
    /// 甜品豆腐花芝麻糊楊枝甘露涼茶檸檬茶凍檸茶鴛鴦
    /// 咸檸七紅豆冰雪糕刨冰、蛋糕店麵包店西餅餅店曲
    /// 奇、茶室酒吧酒館清吧啤酒紅酒白酒威士忌雞尾
    /// 酒、煲仔飯碟頭飯叉燒飯燒鵝飯切雞飯海南雞飯咖
    /// 喱飯乾炒牛河揚州炒飯星洲炒米、粥品及第粥皮蛋
    /// 瘦肉粥艇仔粥油炸鬼糯米雞荷葉飯盆菜、酸菜魚水
    /// 煮魚烤魚麻辣香鍋乾鍋滷水滷味鹵水臘味、散水餅
    /// 唐餅、到會宴會到會、餐券食券餐飲券美食券、訂
    /// 枱訂金訂座訂金餐廳訂金、茶芥加一服務費餐廳服
    /// 務費送餐費外賣運費外賣小費餐廳小費、打邊爐雞
    /// 煲椰子雞酸辣粉喇沙肉骨茶海南雞），唔開新分
    /// 類，一律歸「餐飲」。以前大排檔／點心／糖水／
    /// 宵夜／下午茶／盆菜／到會／餐券全 repo 零命
    /// 中，跌做其他＋轉賬待確認。裸「酒／茶／飯」唔
    /// 入表——酒牌雜費、茶葉購物、學校飯堂分開判，只
    /// 認餐飲複合詞；膳食費／午膳費照舊教育，唔入呢
    /// 度。
    private static let diningExpenseKeywords = [
        "餐飲開支", "餐飲支出", "餐飲費", "餐飲",
        "飲食開支", "飲食支出", "飲食費", "飲食",
        "外食開支", "外食", "食飯錢", "飯錢",
        "餐費", "伙食費", "伙食",
        "早餐", "午餐", "晚餐", "下午茶", "宵夜",
        "早茶", "飲茶", "點心", "大排檔", "茶樓",
        "酒家", "菜館", "小炒", "私房菜",
        "廚師發辦", "omakase", "自助餐", "放題",
        "粵菜", "潮州菜", "客家菜", "順德菜",
        "川菜", "湘菜", "上海菜", "北京菜",
        "泰國菜", "越南菜", "韓國菜", "日本菜",
        "西餐", "法國菜", "意大利菜", "印度菜",
        "素食", "齋菜", "鐵板燒", "壽喜燒",
        "天婦羅", "烏冬", "刀削麵", "餃子",
        "小籠包", "生煎包", "湯包", "雲吞麵",
        "牛腩麵", "魚蛋", "燒賣", "腸粉",
        "蘿蔔糕", "芋頭糕", "馬拉糕", "叉燒包",
        "菠蘿包", "蛋撻", "老婆餅", "糖水",
        "甜品", "豆腐花", "芝麻糊", "楊枝甘露",
        "涼茶", "竹蔗水", "五花茶", "檸檬茶",
        "凍檸茶", "鴛鴦", "咸檸七", "紅豆冰",
        "菠蘿冰", "雪糕", "雪條", "刨冰", "綿綿冰",
        "蛋糕店", "麵包店", "西餅", "餅店", "曲奇",
        "茶室", "酒吧", "酒館", "清吧", "啤酒",
        "紅酒", "白酒", "威士忌", "雞尾酒",
        "煲仔飯", "碟頭飯", "叉燒飯", "燒鵝飯",
        "切雞飯", "海南雞飯", "咖喱飯", "乾炒牛河",
        "揚州炒飯", "星洲炒米", "福建炒飯",
        "生炒糯米飯", "粥品", "及第粥",
        "皮蛋瘦肉粥", "艇仔粥", "魚片粥", "油炸鬼",
        "牛脷酥", "鹹煎餅", "糯米雞", "珍珠雞",
        "荷葉飯", "盆菜", "酸菜魚", "水煮魚",
        // Round61：節日食品（自己食）餐飲——月餅／
        // 糭／年糕／湯圓／節日大餐以前零命中跌其他；
        // 送月餅／月餅禮盒／送糭禮盒送禮社交經
        // diningSocialKeywords 返社交，唔搶（R62）。
        "月餅", "鹹肉糭", "豆沙糭", "糭", "粽",
        "年糕", "湯圓", "聖誕大餐", "聖誕自助餐",
        "除夕大餐", "情人節大餐", "母親節大餐",
        "父親節大餐", "中秋大餐", "節日大餐",
        "mooncake", "rice dumpling",
        "烤魚", "麻辣香鍋", "乾鍋", "滷水", "滷味",
        "鹵水", "臘味", "散水餅", "唐餅", "到會",
        "宴會到會", "餐券", "食券", "餐飲券",
        "飲食券", "美食券", "訂枱訂金", "訂座訂金",
        "餐廳訂金", "茶芥", "加一服務費",
        "餐廳服務費", "送餐費", "外賣運費",
        "外賣小費", "餐廳小費", "打邊爐", "雞煲",
        "椰子雞", "酸辣粉", "喇沙", "肉骨茶",
        "海南雞", "牛肉麵", "雞肉飯", "海鮮炒飯",
        "餐廳", "茶餐廳", "酒樓", "冰室",
        "冰廳", "食肆", "飯店", "燒味", "燒臘",
        "粉麵", "米線", "火鍋", "邊爐", "韓燒",
        "韓烤", "燒肉", "燒烤", "串燒", "壽司",
        "拉麵", "快餐", "外賣", "咖啡", "咖啡店",
        "手搖", "茶飲", "珍珠奶茶", "奶茶",
        "麵包", "蛋糕", "飯堂", "小食部",
        "dining expense", "food expense",
        "eating out", "takeaway", "takeout",
        "breakfast", "lunch", "dinner", "supper",
        "brunch", "dim sum", "yum cha",
        "cha chaan teng", "dai pai dong", "hotpot",
        "hot pot", "buffet", "izakaya", "udon",
        "soba", "tempura", "sukiyaki", "teppanyaki",
        "dessert", "ice cream", "restaurant",
        "dining", "cafe", "coffee", "bakery",
        "wine bar", "cocktail bar"
    ]

    /// Round43：買餸／食材係超市，唔係餐飲——屋企煮
    /// 飯嘅餸菜食材跟買餸慣例歸超市，餐廳入貨先歸雜
    /// 費（見 diningBusinessKeywords，排喺呢度之前
    /// 判）。
    private static let diningSupermarketKeywords = [
        "買餸", "街市買餸", "餸菜", "食材購物",
        "糧油食品", "食材", "午餐肉", "早餐麥片",
        "早餐穀物", "急凍餃子", "冷凍食品",
        "groceries"
    ]

    /// Round43：廚具／餐具／咖啡豆茶葉／酒舖零售係購
    /// 物，唔係餐飲——星巴克買咖啡豆商戶名係餐飲品牌
    /// 先歸餐飲（見 diningCategory），裸咖啡豆／廚具
    /// 先歸購物。
    private static let diningShoppingKeywords = [
        "廚具", "餐具", "廚房用品", "咖啡機",
        "咖啡豆", "茶葉", "茶具", "酒舖", "酒行",
        "買酒", "紅酒禮盒", "餐桌", "餐椅",
        "焗爐", "微波爐", "電飯煲", "氣炸鍋",
        "榨汁機", "攪拌機", "刀具", "砧板", "砂煲",
        "蛋糕模具", "烘焙用品", "kitchenware",
        "coffee beans", "tea leaves", "wine shop"
    ]

    /// Round43：烹飪班／廚藝課程係教育開支，唔係食
    /// 飯餐飲；烹飪工作坊／咖啡拉花堂照舊興趣娛樂，
    /// 喺 diningKind 排除。
    private static let diningEducationKeywords = [
        "烹飪班", "烹飪課程", "廚藝班", "廚藝課程",
        "烘焙班", "烘焙課程", "咖啡班", "拉花班",
        "品酒班", "調酒課程", "侍酒師課程",
        "廚師課程", "餐飲課程", "食品安全課程",
        "食物衞生課程", "食物衛生課程",
        "cooking class", "cooking course",
        "baking class", "culinary course"
    ]

    /// Round43：壽宴／生日宴／入伙宴係社交，唔係一般
    /// 食飯餐飲；婚宴百日宴喪宴謝師宴照舊跟婚禮育兒
    /// 喪禮學校慣例，喺 diningKind 排除。
    private static let diningSocialKeywords = [
        "壽宴", "彌月宴", "生日宴", "入伙宴", "喜宴",
        // Round61：生日飯／冬至飯／中秋飯係同親友
        // 食嘅社交飯局（跟生日宴／團年飯），唔係一
        // 般餐飲；生日蛋糕照舊餐飲。
        "生日飯", "冬至飯", "中秋飯",
        // Round62 sweep 修 Round61：送月餅／月餅禮
        // 盒／送糭送粽／糭粽禮盒係送禮社交，唔係自
        // 己食餐飲——classify 餐飲預檢排社交之前先
        // return，裸月餅／糭入 diningExpense 後呢啲
        // 複合詞俾餐飲搶走（方向照支出、退款照收
        // 入，分類經呢度返社交）。
        "送月餅", "月餅禮盒", "送糭", "送粽",
        "糭禮盒", "粽禮盒",
        "晚宴",
        "birthday banquet", "birthday dinner party"
    ]

    /// Round43：餐廳營運開支係雜費，唔係自己食飯餐
    /// 飲——餐廳入貨食材入貨租金人工同食肆餐飲牌照酒
    /// 牌跟副業營運慣例歸雜費。
    private static let diningBusinessKeywords = [
        "餐廳入貨", "食材入貨", "餐廳租金",
        "餐廳人工", "食肆牌照", "餐飲牌照",
        "酒牌費", "酒牌", "restaurant rent",
        "liquor licence", "liquor license"
    ]

    /// Round43：餐飲／外賣／餐廳退款同退回係收入，跟
    /// 返開支分類「餐飲」，唔當薪金。裸「退款」唔入
    /// 呢度，只認餐飲複合詞；品牌退款（太興退款）靠
    /// diningKind 嘅退款＋品牌泛稱規則認。以前「餐飲
    /// 退款 HKD 68」靠入賬字眼先判收入，裸簡寫變轉賬
    /// 待確認。
    private static let diningIncomeKeywords = [
        "餐飲退款", "餐飲退回", "餐費退款",
        "餐費退回", "外賣退款", "外賣退回",
        "餐廳退款", "餐廳退回", "訂枱訂金退款",
        "訂座訂金退款", "餐券退款", "食券退款",
        "到會退款", "盆菜退款", "點心退款",
        // Round61：節日食品／生日蛋糕退款收入餐飲。
        "月餅退款", "糭退款", "年糕退款",
        "湯圓退款", "聖誕大餐退款", "生日蛋糕退款",
        "糖水退款", "甜品退款", "咖啡退款",
        "奶茶退款", "火鍋退款", "燒肉退款",
        "壽司退款", "茶餐廳退款", "大排檔退款",
        "dining refund", "restaurant refund",
        "takeaway refund", "food delivery refund",
        "meal refund"
    ]

    /// Round43：餐廳廚師侍應收入同餐飲膳食津貼係收
    /// 入，歸「薪金」，唔係自己俾嘅餐費；diningKind
    /// 排除，classify／isKnownExpenseMerchant 另外認
    /// 返薪金。外傭膳食津貼照舊家居，喺 diningKind
    /// 排除，唔入呢度搶。
    private static let diningSalaryKeywords = [
        "餐廳收入", "餐飲收入", "外賣收入",
        "廚師收入", "侍應收入", "餐廳工資",
        "廚師工資", "侍應工資", "餐飲津貼",
        // Round58 sweep 修 Round57：餐飲品牌＋薪金工
        // 資複合詞以前俾裸品牌判做餐飲支出商戶。
        "麥當勞薪金", "麥當勞工資", "麥當勞收入",
        "大家樂薪金", "大家樂工資",
        "星巴克薪金", "星巴克工資",
        "茶餐廳薪金", "茶餐廳工資",
        "餐廳薪金", "廚師薪金", "侍應薪金",
        "膳食津貼", "伙食津貼", "餐費津貼",
        "meal allowance", "dining allowance",
        "restaurant income", "chef income",
        "waiter income"
    ]

    private static let diningExpenseAllKeywords =
        diningBrandKeywords + diningExpenseKeywords
        + diningSupermarketKeywords
        + diningShoppingKeywords
        + diningEducationKeywords + diningSocialKeywords
        + diningBusinessKeywords

    private static let diningCategoryKeywords =
        diningExpenseAllKeywords + diningIncomeKeywords

    /// Round43：餐飲訊息方向種類。開支同退款一律按性
    /// 質分類（見 diningCategory）。
    private enum DiningKind {
        case expense, income
    }

    /// 判斷訊息係邊種餐飲交易，唔係回 nil。企喺食客
    /// 角度：茶餐廳大排檔點心糖水餐費外賣品牌名裸簡
    /// 寫係俾出去嘅錢；退款跟返餐飲。婚宴百日宴喪宴
    /// 謝師宴（社交教育）、學校午膳膳食費（教育）、
    /// 外傭膳食津貼（家居）、烹飪工作坊咖啡拉花品酒
    /// 會桌遊 cafe（娛樂）、寵物食品（雜費）、外賣車
    /// 手收入平台抽佣（薪金雜費）、餐廳裝修（家居購
    /// 物）、餐飲保險（家居醫療）、食物銀行捐款、餐
    /// 飲回贈積分、信用卡還款全部唔入。商戶名優先：
    /// 惠康百佳超市便利店買啤酒咖啡豆照跟商戶表（跟
    /// Round18–42 慣例）。次序重要：實付複合詞贏退款
    /// 收入詞；退款複合詞贏裸餐飲支出詞。餐廳收到餐
    /// 費入賬係供應商收入，冇付款字眼嗰陣判做收入，
    /// 分類嗰陣 allowSupplierIncome 照跟性質。
    private static func diningKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> DiningKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "捐贈", "義賣", "慈善",
                               "donation", "donate",
                               "食物銀行", "惜食堂",
                               "餐飲保險", "保險", "保費",
                               "婚宴", "婚禮", "婚紗", "百日宴",
                               "滿月酒", "滿月宴", "喪宴",
                               "謝師宴", "歡送宴", "退休",
                               // Round52：團年飯／開年飯／
                               // 聚餐／聚會／派對／慶功宴／
                               // 春茗／飯局／請客係社交，唔
                               // 係一般食飯餐飲。
                               "團年飯", "開年飯", "團年宴",
                               "開年宴", "聚餐", "聚會",
                               // CI355：reunion dinner／蜜月旅行
                               // 係社交、買餸津貼係薪金，唔俾餐飲
                               // 預檢搶走（酒樓蜜月旅行同理）。
                               "reunion dinner", "reunion",
                               "蜜月", "買餸津貼", "超市津貼",
                               "派對", "慶功宴", "慶功酒",
                               "春茗", "飯局", "請客",
                               "請食飯", "散水宴",
                               "學校", "午膳",
                               "膳食費", "外傭", "家傭",
                               "工人姐姐", "寵物", "貓糧",
                               "狗糧", "貓罐頭", "狗罐頭",
                               "工作坊", "興趣堂", "興趣班",
                               "咖啡拉花", "品酒會", "品酒課程",
                               "咖啡師課程", "桌遊", "健身",
                               "瑜伽", "普拉提", "醫院", "診所",
                               "營養奶粉", "營養補充",
                               "持續進修", "回贈", "積分兌換",
                               "里數兌換", "餐飲優惠", "飲食優惠",
                               "投資", "股票", "搬屋", "搬遷",
                               "車手收入", "送遞員", "平台抽佣",
                               // GH339：外賣袋／保溫袋係 gig
                               // 營運開支（雜費），唔係餐飲外賣
                               // ——裸「外賣」唔可以搶走分類
                               // （跟商戶表 Round21 排頭一致）。
                               "外賣袋", "保溫袋",
                               "平台結算", "裝修", "緊急基金",
                               "貸款", "債務", "結餘轉戶",
                               "院舍", "護老", "簽證", "移民",
                               "設計費", "顧問費", "停車",
                               "泊車", "管理費", "電費",
                               "水費", "煤氣費", "寬頻"]
                       + diningSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "誠品", "書店", "超市",
                               "便利店", "7-eleven", "circle k",
                               "屈臣氏", "萬寧", "莎莎", "ikea",
                               "宜家", "淘寶", "amazon", "豐澤",
                               "hktvmall", "實惠", "pricerite",
                               "迪卡儂", "decathlon", "街市"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, diningCategoryKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "餐費", "餐飲費", "飲食費", "訂枱訂金",
               "到會費", "盆菜費"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, diningIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "refund"]),
           containsInsuranceKeyword(
               lower, diningBrandKeywords
                   + diningExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, diningExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round43：餐飲分類按性質分——壽宴生日宴社交、
    /// 烹飪班廚藝課程教育、餐廳入貨租金人工牌照雜
    /// 費、買餸食材超市、廚具餐具咖啡豆茶葉酒舖購
    /// 物，其餘茶餐廳大排檔點心糖水火鍋壽司咖啡手搖
    /// 外賣到會餐券一律餐飲。商戶名本身係餐飲品牌
    /// （星巴克買咖啡豆）嗰陣照餐飲，唔俾用品字眼搶
    /// 走；商戶名係用品（咖啡豆／廚具）先歸購物。
    private static func diningCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard diningKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, diningSocialKeywords) {
            return .social
        }
        if containsInsuranceKeyword(
            lower, diningEducationKeywords) {
            return .education
        }
        if containsInsuranceKeyword(
            lower, diningBusinessKeywords) {
            return .misc
        }
        if containsInsuranceKeyword(
            lower, diningSupermarketKeywords) {
            return .supermarket
        }
        if containsInsuranceKeyword(
               merchantLower, diningShoppingKeywords),
           !containsInsuranceKeyword(
               merchantLower, diningBrandKeywords) {
            return .shopping
        }
        if containsInsuranceKeyword(
            merchantLower,
            diningBrandKeywords + diningExpenseKeywords) {
            return .dining
        }
        if containsInsuranceKeyword(
            lower, diningShoppingKeywords) {
            return .shopping
        }
        return .dining
    }

    /// Round44：香港買餸品牌／渠道（百佳惠康一田永
    /// 旺、Market Place／Fusion／Taste／Great Food
    /// Hall、city'super、AEON／UNY／Apita、Donki 驚
    /// 安之殿堂、759阿信屋、優品360、佳寶大生家興華
    /// 潤萬家U購、士多 Ztore／pandamart 網上買餸、街
    /// 市菜市場菜檔肉檔魚檔海鮮檔生果檔豆腐檔、雜貨店
    /// 糧油店凍肉店海味店）。以前 Fusion／Taste／家興
    /// ／士多／pandamart／菜檔肉檔魚檔全 repo 零命
    /// 中，裸「Fusion HKD 150」「菜檔 HKD 120」未知
    /// 商戶＋其他＋轉賬待確認。便利店（7-Eleven／
    /// Circle K）唔入呢度：便利店買嘢跟便利店分類，
    /// 唔俾買餸預檢搶走；HKTVmall 唔入：網購平台消
    /// 費照跟購物慣例，平台車手收入跟自由工作慣例。
    private static let groceryBrandKeywords = [
        "百佳", "惠康", "一田", "永旺", "佳寶食品",
        "佳寶", "大生生活超市", "大生", "家興超市",
        "家興", "華潤萬家", "優品360", "759阿信屋",
        "阿信屋", "驚安之殿堂", "唐吉訶德", "士多",
        "街市", "菜市場", "超級市場", "超市",
        "雜貨店", "糧油店", "凍肉店", "海味店",
        "菜檔", "肉檔", "魚檔", "海鮮檔", "生果檔",
        "水果檔", "豆腐檔", "豬肉檔", "牛肉檔",
        "雞檔", "蛋檔", "糧油雜貨",
        "parknshop", "park n shop", "wellcome",
        "marketplace", "market place", "fusion",
        "taste", "great food hall", "food le parc",
        "city'super", "citysuper", "aeon", "yata",
        "uny", "apita", "donki", "don don donki",
        "vanguard", "u select", "uselect", "ztore",
        "pandamart", "best mart", "ds groceries",
        "supermarket", "grocery store", "wet market"
    ]

    /// Round44：香港買餸開支泛稱／食材／日用品（買餸
    /// 餸菜食材糧油雜貨、蔬菜生果水果、豬牛雞羊肉類
    /// 凍肉排骨雞翼、海鮮鮮魚蝦蟹鮑魚帶子、雞蛋牛奶
    /// 豆漿芝士、食米麵粉意粉即食麵、食油調味料醬油
    /// 生抽蠔油、罐頭食品急凍食品餅乾零食果醬麥片、
    /// 汽水果汁礦泉水、廁紙紙巾洗潔精洗衣液牙膏洗頭
    /// 水沐浴露清潔用品垃圾袋保鮮紙、超市送貨費會員
    /// 費禮券），唔開新分類，一律歸「超市」。以前蔬
    /// 菜／水果／豬肉／海鮮／食米／廁紙／洗潔精全
    /// repo 零命中，跌做其他＋轉賬待確認。裸「蛋／
    /// 米／油／鹽／糖／茶／酒」唔入表——蛋撻餐飲、米
    /// 線餐飲、油站交通、茶葉購物、啤酒餐飲分開判，
    /// 只認買餸複合詞；麵包蛋糕雪糕咖啡奶茶照舊餐
    /// 飲，唔入呢度。奶粉尿片照舊跟育兒慣例歸超市，
    /// 唔入呢度搶育兒判斷。
    private static let groceryExpenseKeywords = [
        "買餸錢", "街市買餸", "超市買餸", "網上買餸",
        "買餸", "餸菜", "食材購物", "食材",
        "糧油食品", "糧油", "雜貨", "日用品",
        "超市開支", "超市支出", "超市購物",
        "超市消費", "買餸開支", "買餸支出",
        "街市開支", "超市送貨費", "買餸送貨費",
        "超市會員費", "超市會員年費", "超市禮券",
        // Round61：辦年貨／賀年食品係屋企買餸儲糧
        // 超市（賀年禮盒送禮先係社交）。
        "辦年貨", "年貨開支", "年貨", "賀年食品",
        "超市券", "蔬菜", "青菜", "生果", "水果",
        "西瓜", "士多啤梨", "提子", "芒果", "榴槤",
        "車厘子", "藍莓", "牛油果", "番茄", "薯仔",
        "洋蔥", "蒜頭", "生薑", "肉類", "豬肉",
        "牛肉", "雞肉", "羊肉", "鴨肉", "凍肉",
        "鮮肉", "排骨", "雞翼", "雞髀", "牛扒",
        "豬扒", "免治肉", "肉丸", "魚丸", "貢丸",
        "海鮮", "鮮魚", "活魚", "蝦仁", "大蝦",
        "龍蝦", "鮑魚", "扇貝", "帶子", "魷魚",
        "八爪魚", "三文魚", "吞拿魚", "鱸魚", "石斑",
        "雞蛋", "鴨蛋", "皮蛋", "鹹蛋", "牛奶",
        "鮮奶", "豆漿", "乳酪", "芝士", "牛油",
        "忌廉", "食米", "白米", "糙米", "糯米",
        "麵粉", "意粉", "通心粉", "即食麵",
        "公仔麵", "米粉", "粉絲", "食油", "橄欖油",
        "花生油", "粟米油", "調味料", "醬油",
        "生抽", "老抽", "蠔油", "魚露", "米醋",
        "黑醋", "食鹽", "砂糖", "冰糖", "胡椒粉",
        "咖喱粉", "五香粉", "罐頭食品", "罐頭湯",
        "午餐肉", "火腿", "香腸", "煙肉",
        "急凍食品", "冷凍食品", "急凍餃子", "餅乾",
        "薯片", "零食", "果醬", "花生醬", "麥片",
        "穀物早餐", "早餐麥片", "飲品", "汽水",
        "可樂", "果汁", "礦泉水", "蒸餾水",
        "樽裝水", "廁紙", "紙巾", "面紙", "濕紙巾",
        "洗潔精", "洗衣液", "洗衣粉", "柔順劑",
        "牙膏", "牙刷", "洗頭水", "護髮素",
        "沐浴露", "番梘", "洗手液", "漂白水",
        "清潔用品", "清潔劑", "垃圾袋", "保鮮紙",
        "錫紙", "廚房紙",
        "groceries", "grocery shopping",
        "household supplies", "toilet paper",
        "laundry detergent", "dish soap",
        "fresh vegetables", "fresh fruit",
        "seafood market"
    ]

    /// Round44：超市街市營運開支係雜費，唔係自己買
    /// 餸——超市街市菜檔入貨、檔租租金人工同食物業牌
    /// 照跟副業營運慣例歸雜費（餐廳入貨食材入貨照舊
    /// 跟餐飲慣例，呢度係後備）。
    private static let groceryBusinessKeywords = [
        "超市入貨", "街市入貨", "菜檔入貨",
        "超市租金", "街市檔租", "菜檔租金",
        "檔口租金", "超市人工", "超市牌照",
        "食物業牌照", "supermarket rent",
        "wet market stall rent"
    ]

    /// Round44：超市／買餸／街市退款同退回係收入，
    /// 跟返開支分類「超市」，唔當薪金。裸「退款」唔
    /// 入呢度，只認買餸複合詞；品牌退款（百佳退款）
    /// 靠 groceryKind 嘅退款＋品牌泛稱規則認。以前
    /// 「超市退款 HKD 50」靠入賬字眼先判收入，裸簡寫
    /// 變轉賬待確認。
    private static let groceryIncomeKeywords = [
        "超市退款", "超市退回", "買餸退款",
        "買餸退回", "百佳退款", "惠康退款",
        "一田退款", "街市退款", "菜檔退款",
        "雜貨退款", "超市禮券退款", "送貨費退款",
        "年貨退款", "賀年食品退款",
        "grocery refund", "supermarket refund",
        "wet market refund"
    ]

    /// Round44：超市街市檔主收入同買餸津貼係收入，
    /// 歸「薪金」，唔係自己俾嘅買餸錢；groceryKind
    /// 排除，classify／isKnownExpenseMerchant 另外
    /// 認返薪金。生果金照舊跟長者福利慣例歸薪金，喺
    /// groceryKind 排除，唔入呢度搶。
    private static let grocerySalaryKeywords = [
        "超市收入", "超市工資", "超市員工薪金",
        "街市收入", "菜檔收入", "肉檔收入",
        "魚檔收入", "海鮮檔收入", "生果檔收入",
        "檔主收入", "賣菜收入", "賣肉收入",
        "賣魚收入", "買餸津貼", "超市津貼",
        "街市津貼", "supermarket income",
        "grocery allowance", "wet market income",
        // Round58 sweep 修 Round57：超市品牌＋薪金工
        // 資複合詞以前俾裸品牌判做買餸支出商戶。
        "惠康薪金", "惠康工資", "惠康收入",
        "百佳薪金", "百佳工資", "百佳收入",
        "一田薪金", "一田工資", "超市薪金",
        "街市薪金", "街市工資"
    ]

    private static let groceryExpenseAllKeywords =
        groceryBrandKeywords + groceryExpenseKeywords
        + groceryBusinessKeywords

    private static let groceryCategoryKeywords =
        groceryExpenseAllKeywords + groceryIncomeKeywords

    /// Round44：買餸訊息方向種類。開支同退款一律按
    /// 性質分類（見 groceryCategory）。
    private enum GroceryKind {
        case expense, income
    }

    /// 判斷訊息係邊種買餸交易，唔係回 nil。企喺買餸
    /// 人角度：超市街市菜檔品牌名食材日用品裸簡寫係
    /// 俾出去嘅錢；退款跟返超市。外食餐費（餐飲）、
    /// 學校午膳（教育）、外傭買餸膳食津貼（家居）、
    /// 寵物食品（雜費）、營養奶粉成人尿片（醫療）、
    /// 生果金（薪金）、烹飪班工作坊（教育娛樂）、超
    /// 市保險裝修訴訟交稅強積金、食物銀行捐款、超市
    /// 優惠回贈積分、信用卡還款全部唔入。商戶名優
    /// 先：便利店買牛奶照跟便利店、萬寧買牙膏照跟購
    /// 物、星巴克買牛奶照跟餐飲（跟 Round18–43 慣
    /// 例）；商戶名本身係超市品牌嗰陣唔俾零售排除搶
    /// 走。次序重要：實付複合詞贏退款收入詞；退款複
    /// 合詞贏裸買餸支出詞。檔主收到買餸錢入賬係供應
    /// 商收入，冇付款字眼嗰陣判做收入，分類嗰陣
    /// allowSupplierIncome 照跟性質。
    private static func groceryKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> GroceryKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "捐贈", "義賣", "慈善",
                               "donation", "donate",
                               "食物銀行", "惜食堂",
                               "保險", "保費",
                               "婚宴", "婚禮", "婚紗", "百日宴",
                               "滿月酒", "滿月宴", "喪宴",
                               "謝師宴", "學校", "午膳",
                               "膳食費", "外傭", "家傭",
                               "工人姐姐", "寵物", "貓糧",
                               "狗糧", "貓罐頭", "狗罐頭",
                               "貓奶粉", "狗奶粉", "狗零食",
                               "貓零食", "寵物零食",
                               "營養奶粉", "營養補充",
                               "安素", "加營素", "成人尿片",
                               "成人紙尿", "生果金", "長生津",
                               "綜援", "牛肉麵", "雞肉飯",
                               "海鮮炒飯", "豬肉餃子",
                               "牛奶公司", "澳洲牛奶",
                               "義順牛奶", "烹飪班",
                               "廚藝課程", "烘焙班",
                               "工作坊", "興趣堂", "興趣班",
                               "咖啡拉花", "品酒會", "桌遊",
                               "健身", "瑜伽", "普拉提",
                               "醫院", "診所", "藥房",
                               "保健品", "維他命", "化妝品",
                               "護膚", "律師", "訴訟", "法庭",
                               "賠償", "和解", "交稅", "稅款",
                               "利得稅", "強積金", "積金易",
                               "投資", "股票", "貸款", "債務",
                               "結餘轉戶", "搬屋", "搬遷",
                               "裝修", "緊急基金", "院舍",
                               "護老", "簽證", "移民",
                               "持續進修", "回贈", "積分兌換",
                               "里數兌換", "超市優惠",
                               "買餸優惠", "停車", "泊車",
                               "管理費", "電費", "水費",
                               "煤氣費", "寬頻",
                               // Round44：芝士蛋糕／火腿通
                               // 粉／牛奶咖啡呢類即食餐飲唔
                               // 好俾食材字眼搶做超市，餐飲
                               // 字眼一律排除（百佳買啤酒麵
                               // 包照跟商戶表超市，唔受影
                               // 響；急凍餃子午餐肉早餐麥片
                               // 跟餐飲買餸慣例照歸超市）。
                               "餐飲", "飲食", "外食", "餐費",
                               "伙食", "早餐", "午餐", "晚餐",
                               "下午茶", "宵夜", "點心",
                               "飲茶", "大排檔", "茶樓",
                               "酒家", "菜館", "小炒",
                               "私房菜", "自助餐", "放題",
                               "粵菜", "潮州菜", "川菜",
                               "泰國菜", "越南菜", "韓國菜",
                               "日本菜", "西餐", "印度菜",
                               "素食", "鐵板燒", "壽喜燒",
                               "天婦羅", "烏冬", "刀削麵",
                               "餃子", "小籠包", "雲吞",
                               "牛腩麵", "魚蛋", "燒賣",
                               "腸粉", "菠蘿包", "蛋撻",
                               "糖水", "甜品", "豆腐花",
                               "涼茶", "檸檬茶", "鴛鴦",
                               "雪糕", "蛋糕", "麵包", "餅店",
                               "酒吧", "啤酒", "紅酒", "白酒",
                               "威士忌", "雞尾酒", "煲仔飯",
                               "碟頭飯", "叉燒飯", "燒鵝飯",
                               "海南雞", "咖喱飯", "乾炒牛河",
                               "炒飯", "粥", "油炸鬼",
                               "糯米雞", "盆菜", "酸菜魚",
                               "滷水", "臘味", "散水餅",
                               "到會", "餐券", "食券", "訂枱",
                               "茶芥", "打邊爐", "雞煲",
                               "酸辣粉", "喇沙", "肉骨茶",
                               "餐廳", "茶餐廳", "酒樓",
                               "冰室", "食肆", "飯店", "燒味",
                               "燒臘", "粉麵", "米線", "火鍋",
                               "邊爐", "韓燒", "燒肉", "燒烤",
                               "串燒", "壽司", "拉麵", "快餐",
                               "外賣", "咖啡", "手搖", "茶飲",
                               "奶茶", "飯堂", "小食部",
                               // CI355：一芳水果茶係手搖餐飲，
                               // 唔俾「水果」食材字眼搶做超市。
                               "一芳", "水果茶",
                               "漢堡", "薄餅", "披薩",
                               "三文治", "雞蛋仔", "通粉", "布甸",
                               "布丁", "廚具", "餐具",
                               "咖啡豆", "茶葉", "酒舖",
                               "電器", "傢俬", "家具", "玩具",
                               "課程", "學費", "補習", "美容",
                               "理髮", "髮型", "車費", "巴士",
                               "港鐵", "的士", "油站", "隧道",
                               "訂閱", "水電煤"]
                       + grocerySalaryKeywords) {
            return nil
        }
        let retailMerchants = ["誠品", "書店", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "屈臣氏", "萬寧", "莎莎", "ikea",
                               "宜家", "淘寶", "amazon", "豐澤",
                               "hktvmall", "實惠", "pricerite",
                               "迪卡儂", "decathlon", "星巴克",
                               "麥當勞", "茶餐廳", "餐廳",
                               "酒樓", "藥房"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, groceryBrandKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "買餸實付", "超市實付", "街市實付",
               "實付買餸"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, groceryIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "refund"]),
           containsInsuranceKeyword(
               lower, groceryBrandKeywords
                   + groceryExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, groceryExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round44：買餸分類按性質分——超市入貨街市檔租
    /// 租金人工牌照雜費，其餘超市街市菜檔食材日用品
    /// 送貨費會員費禮券一律超市。便利店／購物／餐飲
    /// 商戶名優先喺 groceryKind 排除，唔入呢度。
    private static func groceryCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard groceryKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, groceryBusinessKeywords) {
            return .misc
        }
        return .supermarket
    }

    /// Round45：香港日常交通品牌／營運商（港鐵輕鐵機
    /// 場快綫、九巴龍運城巴嶼巴、專線紅色綠色小巴、
    /// 香港電車叮叮、天星小輪新渡輪珀麗灣客運街渡、
    /// 的士飛的 HKTaxi Uber Taxi、機場巴士跨境直通巴
    /// 士港珠澳金巴、高鐵、穿梭接駁巴士、共享單車）。
    /// 以前輕鐵／嶼巴／專線小巴／新渡輪／街渡／金巴
    /// ／高鐵／飛的／穿梭巴士全 repo 零命中，裸「輕
    /// 鐵 HKD 7」「專線小巴 HKD 12」未知商戶＋其他
    /// ＋轉賬待確認。八達通／樂悠咭唔入呢度：增值係
    /// 轉賬（isOctopusTopUp 先判）、用卡俾車費靠車費
    /// 字眼同商戶表；Uber Eats 唔入：外賣跟餐飲慣例，
    /// 喺 transportKind 排除。
    private static let transportBrandKeywords = [
        "港鐵", "香港鐵路", "輕鐵", "機場快綫", "機場快線",
        "九巴", "龍運巴士", "龍運", "城巴", "嶼巴",
        "新大嶼山巴士", "專線小巴", "紅色小巴", "綠色小巴",
        "紅小巴", "綠小巴", "小巴", "巴士公司", "巴士",
        "香港電車", "電車", "叮叮車", "叮叮",
        "天星小輪", "新渡輪", "珀麗灣客運", "愉景灣渡輪",
        "街渡", "渡輪", "小輪",
        "的士", "飛的", "機場巴士", "跨境巴士", "直通巴士",
        "港珠澳穿梭巴士", "港珠澳金巴", "金巴",
        "高鐵", "穿梭巴士", "接駁巴士", "屋苑巴士",
        "共享單車", "單車租賃", "租單車",
        "mtr", "light rail", "airport express",
        "kmb", "long win bus", "citybus", "nlb bus",
        "green minibus", "red minibus", "minibus",
        "hk tramways", "tramways", "star ferry",
        "sun ferry", "discovery bay ferry",
        "hktaxi", "uber taxi", "uber", "taxi",
        "airport bus", "cross-boundary bus",
        "shuttle bus", "helloride", "bike rental"
    ]

    /// Round45：香港交通開支泛稱／票證（車費交通費乘
    /// 車費通勤費、交通開支公共交通、港鐵全月通都會
    /// 票日票、九巴電車天星月票、車票船票、八達通車
    /// 費扣賬），唔開新分類，一律歸「交通」。以前車
    /// 費／交通費淨係方向詞，分類表冇，裸「車費 HKD
    /// 12」「交通費 HKD 800」跌做其他；月票淨係訂閱
    /// 目錄有，parser 認唔到。裸「車／票／船」唔入
    /// 表——婚車社交、校巴教育、寵物的士雜費、門票
    /// 娛樂、釣魚船費興趣分開判，只認交通複合詞；停
    /// 車油站隧道車保照舊跟 Round22 車主慣例，唔入
    /// 呢度搶。
    private static let transportExpenseKeywords = [
        "車費", "交通費", "乘車費", "通勤費", "交通開支",
        "交通支出", "公共交通", "乘車", "通勤",
        "港鐵全月通", "全月通", "港鐵都會票", "都會票",
        "港鐵日票", "遊客全日通", "九巴月票", "巴士月票",
        "電車月票", "天星小輪月票", "渡輪月票", "月票",
        "車票", "船票", "高鐵車票", "高鐵票",
        "八達通車費", "八達通扣賬", "學生乘車", "學生車費",
        "長者乘車", "兩蚊乘車", "復康巴士",
        "transport expense", "transport fare",
        "bus fare", "mtr fare", "taxi fare",
        "ferry fare", "monthly pass", "mtr monthly pass",
        "city saver", "commute cost", "commuting cost"
    ]

    /// Round45：交通營運開支係雜費，唔係自己搭車——
    /// 的士車租租金、小巴租金牌照、車隊租金、巴士公
    /// 司運輸公司租金人工跟副業營運慣例歸雜費。車位
    /// 租金照舊跟 Round22 歸交通，唔入呢度。
    private static let transportBusinessKeywords = [
        "的士車租", "的士租金", "的士車行租金",
        "小巴租金", "小巴牌照費", "的士牌照費",
        "車隊租金", "巴士公司租金", "巴士公司人工",
        "運輸公司租金", "運輸公司人工", "運輸公司牌照",
        "taxi rental fee", "minibus licence fee"
    ]

    /// Round45：車費／月票／營運商退款同退回係收入，
    /// 跟返開支分類「交通」，唔當薪金。裸「退款」唔
    /// 入呢度，只認交通複合詞；品牌退款（港鐵退款）
    /// 靠 transportKind 嘅退款＋品牌泛稱規則認。以前
    /// 「車費退款 HKD 12」靠入賬字眼先判收入，裸簡寫
    /// 變轉賬待確認。車費回贈係營運商回贈，跟返交通
    /// （公共交通補貼係政府補貼，歸薪金，見下面）。
    private static let transportIncomeKeywords = [
        "車費退款", "車費退回", "交通退款", "交通退回",
        "月票退款", "月票退回", "全月通退款",
        "都會票退款", "港鐵退款", "九巴退款",
        "巴士退款", "小巴退款", "電車退款",
        "的士退款", "渡輪退款", "天星小輪退款",
        "高鐵退款", "車票退款", "船票退款",
        "車費回贈", "乘車回贈",
        // Round46 compile sweep 修 Round45：品牌／票證
        // 「退回」複合詞同退款一樣係收入跟返交通（以前
        // 得車費／月票退回，港鐵退回靠裸退回先判到）。
        "港鐵退回", "九巴退回", "巴士退回", "小巴退回",
        "電車退回", "的士退回", "渡輪退回",
        "天星小輪退回", "高鐵退回", "車票退回",
        "船票退回", "全月通退回", "都會票退回",
        "fare refund", "transport refund",
        "monthly pass refund", "mtr refund",
        "bus fare refund", "taxi refund",
        // Round55 sweep 修 Round54：高鐵票／船票
        // 回贈以前俾 transportKind 支出詞搶走，
        // looksLikeIncome 認唔到、裸標題當已知消
        // 費商戶（跟機票回贈一樣係收入跟返交通）。
        "高鐵票回贈", "高鐵車票回贈",
        "船票回贈", "港澳船票回贈",
        "港澳船票退款", "港澳船票退回"
    ]

    /// Round45：交通補貼／車船津貼同司機營運收入係收
    /// 入，歸「薪金」，唔係自己俾嘅車費；transportKind
    /// 排除，classify／isKnownExpenseMerchant 另外認
    /// 返薪金。以前交通補貼全 repo 零命中，入賬跌做
    /// 其他；的士司機收入靠「司機收入」啱啱好歸薪
    /// 金，巴士小巴司機工資冇表。車船津貼照舊跟學生
    /// 資助慣例歸薪金，喺呢度一齊認。
    private static let transportSalaryKeywords = [
        "交通補貼", "車費補貼", "公共交通補貼",
        "公共交通費用補貼", "交通津貼", "車費津貼",
        "車船津貼", "乘車津貼",
        "的士司機收入", "的士收入", "巴士司機收入",
        "巴士司機工資", "小巴司機收入", "小巴司機工資",
        "司機工資", "港鐵員工薪金", "巴士公司薪金",
        // GH339：裸「司機收入」（Uber 司機收入）同的士／
        // 巴士司機收入一樣係收入歸薪金——以前得複合詞，
        // Uber 品牌字眼俾 transportKind 搶做交通支出，
        // classify／parse 都錯；入表後 transportKind 排除、
        // 分類方向一齊拗返薪金（裸 Uber 照舊交通）。
        "司機收入",
        // Round46 compile sweep 修 Round45：港鐵／巴士
        // ／的士工資、司機佣金獎金、巴士小巴港鐵收入係
        // 收入歸薪金（以前俾品牌字眼判做交通支出／供應
        // 商收入，分類方向都錯）。
        "港鐵工資", "巴士工資", "的士工資", "小巴工資",
        "司機佣金", "司機獎金", "巴士收入", "小巴收入",
        "港鐵收入",
        "運輸公司薪金",
        // Round58 sweep 修 Round57：交通品牌＋薪金工
        // 資複合詞以前俾裸品牌判做交通支出商戶。
        "九巴薪金", "九巴工資", "港鐵薪金",
        "巴士薪金", "的士薪金", "小巴薪金",
        "司機薪金", "運輸公司工資",
        "transport allowance", "transport subsidy",
        "fare subsidy", "taxi driver income",
        "bus driver wages"
    ]

    private static let transportExpenseAllKeywords =
        transportBrandKeywords + transportExpenseKeywords
        + transportBusinessKeywords

    private static let transportCategoryKeywords =
        transportExpenseAllKeywords + transportIncomeKeywords

    /// Round45：交通訊息方向種類。開支同退款一律按性
    /// 質分類（見 transportCategory）。
    private enum TransportKind {
        case expense, income
    }

    /// 判斷訊息係邊種交通交易，唔係回 nil。企喺乘客
    /// 角度：港鐵巴士小巴電車渡輪的士品牌名車費月票
    /// 裸簡寫係俾出去嘅錢；退款跟返交通。婚車婚禮
    /// （社交）、校巴學校（教育）、外傭交通費（家
    /// 居）、寵物的士（雜費）、機票航班旅行團酒店
    /// （旅遊）、救護車（醫療）、車保保險（保險預
    /// 檢）、健身月票門票（娛樂）、學車駕駛課程（教
    /// 育）、交通意外賠償訴訟（法律）、搬運搬屋（家
    /// 居）、交通補貼司機收入（薪金）、捐款、信用卡
    /// 還款全部唔入。商戶名優先：惠康買嘢順便提港鐵
    /// 站、餐廳酒樓超市便利店健身中心醫院商戶照跟商
    /// 戶表，唔俾交通預檢搶走（跟 Round18–44 慣
    /// 例）；商戶名本身係交通品牌嗰陣唔俾零售排除搶
    /// 走。次序重要：實付複合詞贏退款收入詞；退款複
    /// 合詞贏裸車費支出詞。營運商收到車費入賬係供應
    /// 商收入，冇付款字眼嗰陣判做收入，分類嗰陣
    /// allowSupplierIncome 照跟性質。八達通增值唔入
    /// 呢度判方向：增值字眼喺 parse 覆寫嗰陣擋住，
    /// 照舊轉賬。
    private static func transportKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> TransportKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "捐贈", "義賣", "慈善",
                               "donation", "donate",
                               "保險", "保費", "車保",
                               "婚車", "婚禮", "婚宴", "婚紗",
                               "校巴", "校車", "學校", "學生接送",
                               "保姆車", "外傭", "家傭",
                               "工人姐姐", "寵物", "pet taxi",
                               "機票", "航班", "航空", "旅行團",
                               "酒店", "民宿", "救護車",
                               "健身", "瑜伽", "普拉提",
                               "迪士尼", "海洋公園", "門票",
                               "玩具", "學車", "駕駛課程",
                               "駕駛考試", "律師", "訴訟",
                               "法庭", "賠償", "和解",
                               "交稅", "稅款", "利得稅",
                               "強積金", "積金易", "投資",
                               "股票", "貸款", "債務",
                               "結餘轉戶", "搬屋", "搬運",
                               "搬遷", "裝修", "緊急基金",
                               "院舍", "護老", "簽證", "移民",
                               "uber eats", "外賣平台",
                               "課程", "學費", "補習"]
                       + transportSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["誠品", "書店", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "屈臣氏", "萬寧", "莎莎", "ikea",
                               "宜家", "淘寶", "amazon", "豐澤",
                               "hktvmall", "實惠", "pricerite",
                               "迪卡儂", "decathlon", "星巴克",
                               "麥當勞", "茶餐廳", "餐廳",
                               "酒樓", "藥房", "超市", "百佳",
                               "惠康", "街市", "健身中心",
                               "醫院", "診所", "學校", "幼稚園"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, transportBrandKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "車費實付", "交通實付", "月票實付",
               "實付車費"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, transportIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "refund"]),
           containsInsuranceKeyword(
               lower, transportBrandKeywords
                   + transportExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, transportExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round45：交通分類按性質分——的士車租小巴租金
    /// 車隊租金人工牌照雜費，其餘港鐵巴士小巴電車渡
    /// 輪的士車費月票一律交通。零售商戶優先喺
    /// transportKind 排除，唔入呢度。
    private static func transportCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard transportKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, transportBusinessKeywords) {
            return .misc
        }
        return .transport
    }


    /// Round46：香港水電煤寬頻電話品牌／供應商（中電
    /// 中華電力、港燈香港電燈、煤氣公司香港中華煤
    /// 氣、水務署、香港寬頻、網上行、香港電訊、數
    /// 碼通、CSL、3香港和記電訊、中國移動香港、有
    /// 線寬頻）。以前香港電燈／中國移動／網上行／
    /// CSL／固網全 repo 零命中，裸「中國移動香港
    /// HKD 188」「網上行 HKD 298」未知商戶＋其他＋
    /// 轉賬待確認。now TV／有線電視係影視訂閱、中
    /// 電電動車充電跟 Round22 交通，喺 utilitiesKind
    /// 排除。英文品牌用字界判斷，hkt 唔會子字串中
    /// HKTVmall；品牌貼住中文月費（csl月費）字界唔
    /// 成立，複合詞另外入表。
    private static let utilitiesBrandKeywords = [
        "中電", "中華電力", "港燈", "香港電燈",
        "煤氣公司", "香港中華煤氣", "中華煤氣", "煤氣",
        "水務署", "水務", "香港寬頻", "網上行",
        "香港電訊", "數碼通", "中國移動香港", "中國移動",
        "3香港", "和記電訊", "有線寬頻",
        "csl月費", "smartone月費", "hkbn月費",
        "hkt月費", "cmhk月費", "3hk月費",
        "clp power", "clp", "hk electric", "hong kong electric",
        "hongkong electric", "towngas",
        "water supplies department", "water supplies",
        "hkbn", "netvigator", "hkt", "smartone",
        "csl", "cmhk", "3hk", "three hk",
        "hutchison telecom", "i-cable broadband"
    ]

    /// Round46：水電煤寬頻電話開支泛稱（電費水費煤
    /// 氣費水電費水電煤、寬頻費寬頻月費上網費、電
    /// 話費固網手提流動電話費手機電話月費、漫遊數
    /// 據上台轉台 SIM 卡費、電訊費公用事業費、按金
    /// 轉名），唔開新分類，一律歸「家居水電」。以前
    /// 水電費／上網費／固網電話費／手提電話費／漫
    /// 遊費／數據費／上台費分類表冇，裸簡寫跌做其
    /// 他。裸「電／水／電話／手機」唔入表——電影電
    /// 視訂閱、手機購物分開判，只認複合詞；管理費
    /// 差餉照舊跟 Round23，唔入呢度搶。
    private static let utilitiesExpenseKeywords = [
        "電費", "水費", "煤氣費", "水電費", "水電煤費",
        "水電煤", "寬頻費", "寬頻月費", "寬頻",
        "上網費", "電話費", "固網電話費", "固網費",
        "手提電話費", "流動電話費", "手機月費",
        "電話月費", "電訊費", "漫遊費", "數據費",
        "上台費", "轉台費", "sim卡費", "儲值卡費",
        "公用事業費", "電費按金", "水費按金",
        "煤氣按金", "寬頻按金", "電話按金",
        "寬頻安裝費", "電費轉名", "水費轉名",
        "煤氣轉名", "水電煤轉名",
        "electricity bill", "electric bill",
        "water bill", "gas bill", "utility bill",
        "utilities", "broadband fee", "broadband",
        "internet fee", "phone bill", "mobile bill",
        "roaming fee", "telecom fee"
    ]

    /// Round46：商用公用事業係雜費，唔係自己屋企水
    /// 電——商舖／寫字樓／公司水電費、電訊舖租金、
    /// 寬頻電訊公司租金人工跟營運開支慣例歸雜費。
    private static let utilitiesBusinessKeywords = [
        "商舖水電費", "商舖電費", "寫字樓水電費",
        "公司水電費", "公司電費", "店舖水電費",
        "電訊舖租金", "電話舖租金",
        "寬頻公司租金", "寬頻公司人工",
        "電訊公司租金", "電訊公司人工",
        "shop utilities", "office utilities"
    ]

    /// Round46：電費水費煤氣費寬頻電話費退款退回、
    /// 供應商回贈、按金退回同業主收租客水電費係收
    /// 入，跟返「家居水電」，唔當薪金。裸「退款／按
    /// 金退回」唔入呢度，只認水電複合詞；品牌退款
    /// 靠 utilitiesKind 退款＋品牌規則認。以前「電
    /// 費退款 HKD 200」裸簡寫變轉賬待確認，電費回
    /// 贈全 repo 零命中。
    private static let utilitiesIncomeKeywords = [
        "電費退款", "電費退回", "水費退款", "水費退回",
        "煤氣費退款", "煤氣費退回", "寬頻退款",
        "寬頻退回", "電話費退款", "電話費退回",
        "上網費退款", "中電退款", "港燈退款",
        "煤氣退款", "水務署退款", "香港寬頻退款",
        "電費回贈", "中電回贈", "港燈回贈",
        "煤氣回贈", "寬頻回贈", "電話費回贈",
        // Round47 compile sweep 修 Round46：水費／煤氣
        // 費／上網費回贈以前冇入表，裸簡寫俾電費水費
        // 支出詞判做支出；品牌退回複合詞同退款一樣係
        // 收入跟返家居水電，唔靠裸退回先判到。
        "水費回贈", "煤氣費回贈", "上網費回贈",
        "水務署回贈", "香港寬頻回贈",
        "中電退回", "港燈退回", "煤氣退回",
        "水務署退回", "香港寬頻退回", "數碼通退回",
        "電費按金退回", "水費按金退回",
        "煤氣按金退回", "寬頻按金退回",
        "電話按金退回", "租客水電費", "租客電費",
        "租客水費", "收租客水電",
        "electricity refund", "water bill refund",
        "gas bill refund", "broadband refund",
        "phone bill refund", "utility refund",
        "electricity rebate"
    ]

    /// Round46：政府電費補貼／電費紓緩、水費寬頻電
    /// 話費補貼同水電煤寬頻電訊員工薪金係收入，歸
    /// 「薪金」；utilitiesKind 排除，classify 另外
    /// 認返薪金。以前電費補貼／電費紓緩全 repo 零
    /// 命中，入賬跌做其他；上網費津貼照舊跟
    /// Round37 歸薪金，唔俾上網費支出詞搶走。
    private static let utilitiesSalaryKeywords = [
        "電費補貼", "政府電費補貼", "電費紓緩",
        "電費紓緩計劃", "水費補貼", "寬頻補貼",
        "電話費補貼", "電費津貼", "上網費津貼",
        "中電員工薪金", "中電薪金", "港燈員工薪金",
        "港燈薪金", "水務署薪金", "煤氣公司薪金",
        "電訊公司薪金", "香港寬頻薪金", "數碼通薪金",
        // Round47 compile sweep 修 Round46：中電／港燈
        // ／寬頻電訊工資、收入、佣金、獎金係收入歸薪
        // 金（以前俾品牌字眼判做家居支出／供應商收
        // 入，分類方向都錯，同 Round46 修港鐵工資一
        // 樣）。電費收入唔入：供應商收到電費照歸家居。
        "中電工資", "港燈工資", "煤氣公司工資",
        "水務署工資", "香港寬頻工資", "寬頻公司工資",
        "電訊公司工資", "數碼通工資", "中國移動工資",
        "香港電訊工資",
        "中電收入", "港燈收入", "煤氣公司收入",
        "水務署收入", "香港寬頻收入", "寬頻收入",
        "電訊收入",
        "中電佣金", "寬頻佣金", "電訊佣金",
        "中電獎金", "港燈獎金", "電訊獎金",
        // Round58 sweep 修 Round57：電訊／寬頻泛稱＋
        // 薪金複合詞以前俾水電字眼判做家居支出。
        "電訊薪金", "寬頻薪金",
        "electricity subsidy", "utility subsidy",
        "electricity allowance"
    ]

    private static let utilitiesExpenseAllKeywords =
        utilitiesBrandKeywords + utilitiesExpenseKeywords
        + utilitiesBusinessKeywords

    private static let utilitiesCategoryKeywords =
        utilitiesExpenseAllKeywords + utilitiesIncomeKeywords

    /// Round46：水電煤寬頻電話訊息方向種類。
    private enum UtilitiesKind {
        case expense, income
    }

    /// 判斷訊息係邊種水電煤寬頻電話交易，唔係回
    /// nil。住戶角度：品牌名電費水費寬頻電話費裸簡
    /// 寫係俾出去嘅錢；退款按金退回跟返家居水電。
    /// 電動車充電（交通）、上網費津貼電費補貼員工
    /// 薪金（薪金）、外傭電話費（家居）、水電工程
    /// 裝修（家居）、寬頻電視 now TV（訂閱）、煤氣
    /// 爐熱水爐（購物）、管理費差餉（業主）、保險
    /// （預檢）、學校課程、捐款、信用卡還款全部唔
    /// 入。商戶名優先：惠康買嘢順便交電費、豐澤買
    /// 煤氣爐照跟商戶表；商戶名本身係水電品牌嗰陣
    /// 唔俾零售排除搶走。實付複合詞贏退款收入詞；
    /// 退款複合詞贏裸電費支出詞。供應商收到電費入
    /// 賬係供應商收入，冇付款字眼判做收入，分類嗰
    /// 陣 allowSupplierIncome 照跟性質。
    private static func utilitiesKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> UtilitiesKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "捐贈", "義賣", "慈善",
                               "donation", "donate",
                               "保險", "保費",
                               "婚禮", "婚宴", "學校", "校巴",
                               "外傭", "家傭", "工人姐姐",
                               "寵物", "機票", "航班", "酒店",
                               "健身", "門票", "課程", "學費",
                               "補習", "律師", "訴訟", "賠償",
                               "交稅", "稅款", "強積金",
                               "投資", "股票", "貸款", "債務",
                               "結餘轉戶", "裝修", "水電工程",
                               "電動車充電", "汽車充電",
                               "充電樁", "充電站", "充電費",
                               "寬頻電視", "有線電視",
                               "now tv", "nowtv", "電視費",
                               "netflix", "訂閱",
                               "煤氣爐", "熱水爐", "煮食爐",
                               "管理費", "差餉", "地租",
                               "按揭", "供樓", "交租", "房租",
                               "搬屋", "搬遷", "緊急基金",
                               "院舍", "護老", "簽證", "移民",
                               "uber eats", "外賣平台"]
                       + utilitiesSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["誠品", "書店", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "屈臣氏", "萬寧", "莎莎", "ikea",
                               "宜家", "淘寶", "amazon", "豐澤",
                               "hktvmall", "實惠", "pricerite",
                               "迪卡儂", "decathlon", "星巴克",
                               "麥當勞", "茶餐廳", "餐廳",
                               "酒樓", "藥房", "超市", "百佳",
                               "惠康", "街市", "健身中心",
                               "醫院", "診所", "學校", "幼稚園"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, utilitiesBrandKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "電費實付", "水電實付", "寬頻實付",
               "電話費實付", "實付電費"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, utilitiesIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "refund"]),
           containsInsuranceKeyword(
               lower, utilitiesBrandKeywords
                   + utilitiesExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, utilitiesExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round46：分類按性質分——商舖寫字樓公司水電、
    /// 電訊舖租金、寬頻電訊公司租金人工雜費，其餘
    /// 中電港燈煤氣水務寬頻電話一律家居水電。
    private static func utilitiesCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard utilitiesKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, utilitiesBusinessKeywords) {
            return .misc
        }
        return .home
    }

    /// Round47：香港購物品零售品牌／商場（崇光連卡
    /// 佛永安先施裕華千色店、海港城太古廣場又一城
    /// 朗豪坊時代廣場、卓悅卡萊美莎莎屈臣氏萬寧、
    /// 豐澤百老匯蘇寧中原電器、淘寶天貓京東拼多多
    /// HKTVmall、宜家實惠日本城無印、優衣庫佐丹奴
    /// G2000、周大福六福周生生、Cartier Rolex
    /// Chanel Gucci 等）。以前崇光／京東／天貓／卓
    /// 悅／海港城／周生生全 repo 零命中，裸「崇光
    /// HKD 1,299」「京東 HKD 499」未知商戶＋其他＋
    /// 轉賬待確認。百老匯院線係戲院、APPLE.COM/BILL
    /// 係訂閱、周大福人壽係保險，喺 shoppingKind 排
    /// 除。英文品牌用字界判斷，sasa／fila 唔會子字
    /// 串亂中；唔入裸 gu／cos／apm／coach／vans／
    /// guess／diesel，太易誤中其他意思。
    private static let shoppingBrandKeywords = [
        "崇光", "連卡佛", "永安百貨", "先施百貨",
        "先施", "裕華國貨", "裕華", "千色店",
        "百貨公司", "海港城", "太古廣場", "又一城",
        "朗豪坊", "時代廣場", "希慎廣場", "德福廣場",
        "奧海城", "新城市廣場", "屯門市廣場",
        "荃灣廣場", "青衣城", "東薈城", "旺角中心",
        "葵涌廣場", "波鞋街", "鴨寮街", "黃金商場",
        "高登電腦中心", "信和中心", "圓方",
        "置地廣場", "利園", "大埔超級城", "上水廣場",
        "元朗廣場", "將軍澳中心", "卓悅", "卡萊美",
        "莎莎", "屈臣氏", "萬寧", "松本清",
        "豐澤", "百老匯", "蘇寧", "中原電器",
        "電器幫", "衛訊", "小米之家", "三星",
        "索尼", "樂聲", "飛利浦", "戴森", "華為",
        "華碩", "宏碁", "聯想", "任天堂",
        "淘寶", "天貓", "京東", "拼多多", "閑魚",
        "旋轉拍賣", "宜家", "實惠", "日本城",
        "名創優品", "無印良品", "優之良品",
        "優衣庫", "佐丹奴", "班尼路", "堡獅龍",
        "鱷魚恤", "馬拉松體育", "運動家", "迪卡儂",
        "周大福", "六福珠寶", "六福", "周生生",
        "謝瑞麟", "景福珠寶", "金至尊", "卡地亞",
        "蒂芙尼", "勞力士", "歐米茄", "浪琴",
        "香奈兒", "迪奧", "古馳", "愛馬仕",
        "普拉達", "巴寶莉", "蔻馳", "瓏驤", "思琳",
        "羅意威", "巴黎世家", "聖羅蘭", "紀梵希",
        "華倫天奴", "范思哲", "阿瑪尼",
        "sogo", "lane crawford",
        "wing on department store", "citistore",
        "colourmix", "harbour city", "pacific place",
        "festival walk", "langham place",
        "times square", "hysan place",
        "telford plaza", "olympian city",
        "new town plaza", "citygate outlets",
        "watsons", "mannings", "sasa", "matsukiyo",
        "fortress", "broadway", "suning", "samsung",
        "sony", "panasonic", "philips", "dyson",
        "bose", "jbl", "huawei", "asus", "acer",
        "lenovo", "nintendo", "apple store",
        "applestore", "taobao", "tmall", "jd.com",
        "pinduoduo", "hktvmall", "amazon", "ebay",
        "shein", "asos", "iherb", "zalora",
        "farfetch", "ssense", "stockx", "ikea",
        "pricerite", "japan home", "miniso", "muji",
        "uniqlo", "zara", "h&m", "bershka",
        "pull&bear", "stradivarius", "massimo dutti",
        "arket", "giordano", "baleno", "bossini",
        "g2000", "bauhaus", "nike", "adidas",
        "new balance", "puma", "skechers", "fila",
        "converse", "timberland", "clarks", "ecco",
        "aldo", "pedro", "charles & keith",
        "michael kors", "kate spade", "tory burch",
        "longchamp", "furla", "bally", "celine",
        "loewe", "balenciaga", "givenchy",
        "valentino", "versace", "armani", "lacoste",
        "levi's", "calvin klein", "hollister",
        "abercrombie", "superdry", "ted baker",
        "moncler", "patagonia", "salomon", "hoka",
        "asics", "mizuno", "saucony", "cartier",
        "tiffany", "rolex", "omega", "longines",
        "iwc", "panerai", "chanel", "dior", "gucci",
        "hermes", "prada", "burberry", "ferragamo",
        "saint laurent", "bottega veneta",
        "louis vuitton", "ralph lauren",
        "tommy hilfiger", "hugo boss",
        "vivienne westwood", "alexander mcqueen",
        "decathlon", "gigasports", "sportshouse",
        "toys r us", "lego", "carousell"
    ]

    /// Round47：購物開支泛稱（購物網購買嘢訂貨集運
    /// 手信花束、百貨商場購物、電器家電電子產品手
    /// 機電腦遊戲機、雪櫃洗衣機冷氣機電視機、梳化
    /// 床褥衣櫃書枱地氈床單枕頭毛巾收納箱、玩具樂
    /// 高運動用品、珠寶金飾手錶、退貨費），唔開新
    /// 分類，一律歸「購物」。以前網購／訂貨／集運／
    /// 手信／雪櫃／梳化分類表冇，裸簡寫跌做其他。
    /// 裸「銀包」唔入表——係付款方式；送貨費／運費
    /// 唔入——超市送貨費、外賣運費、寄貨運費各跟原
    /// 本慣例，只認網購送貨費／集運費複合詞。
    private static let shoppingExpenseKeywords = [
        "購物開支", "購物支出", "購物", "網上購物",
        "網購", "買嘢", "訂貨", "集運費", "集運",
        "轉運費", "網購運費", "網購送貨費", "手信",
        "伴手禮", "花束", "鮮花", "花店", "百貨",
        "商場購物", "門市購物", "零售店", "專櫃",
        "電器", "家電", "電子產品", "手機",
        "手提電腦", "平板電腦", "電腦", "智能手錶",
        "耳機", "相機", "鏡頭", "遊戲機", "雪櫃",
        "洗衣機", "冷氣機", "電視機", "焗爐",
        "微波爐", "電飯煲", "風筒", "吸塵機",
        "除濕機", "空氣清新機", "暖爐", "風扇",
        "枱燈", "梳化", "床褥", "床架", "衣櫃",
        "書枱", "餐枱", "餐椅", "辦公椅", "地氈",
        "床單", "被袋", "枕頭", "毛巾", "收納箱",
        "衣架", "垃圾桶", "廚房用品", "家居用品",
        "家品", "傢俬", "家具", "玩具", "樂高",
        "運動用品", "健身用品", "體育用品", "珠寶",
        "金飾", "首飾", "頸鏈", "耳環", "手鐲",
        "戒指", "手錶", "退貨費", "退貨運費",
        "換貨費", "shopping", "online shopping",
        "department store", "electronics",
        "appliance", "appliances", "smartphone",
        "laptop", "smartwatch", "game console",
        "ps5", "xbox", "refrigerator",
        "washing machine", "air conditioner",
        "television", "microwave", "vacuum cleaner",
        "sofa", "mattress", "wardrobe",
        // GH334：唔入 carpet——Round18／51 規格
        // CARPET 歸其他（唔好誤中寵物 pet），中文
        // 地氈照舊購物。
        "pillow", "towel", "storage box", "souvenir",
        "souvenirs", "flowers", "florist",
        "jewellery", "jewelry", "necklace",
        "earrings", "bracelet", "furniture"
    ]

    /// Round47：服飾按性質歸「服飾」（買衫衫褲鞋襪
    /// 衣物外套牛仔褲連身裙、波鞋皮鞋高踭鞋、手袋
    /// 背囊皮具），唔跌去購物／其他；時裝品牌裸名
    /// （UNIQLO／Zara）照舊跟既有慣例歸購物，明講
    /// 買衫先按性質歸服飾。校服校鞋教育、童裝服飾
    /// （育兒）、婚紗姊妹裙社交、運動鞋跑鞋購物
    /// （健身），喺 shoppingKind 排除或者唔入表。
    private static let shoppingClothingKeywords = [
        "服飾", "買衫", "買鞋", "衫褲鞋襪", "衣物", "衣服",
        "上衣", "外套", "羽絨褸", "防曬衣",
        "牛仔褲", "長褲", "短褲", "西褲", "休閒褲",
        "連身裙", "長裙", "短裙", "半截裙", "恤衫",
        "t恤", "衛衣", "毛衣", "內衣", "內褲",
        "襪", "波鞋", "皮鞋", "高踭鞋", "涼鞋",
        "拖鞋", "布鞋", "帆布鞋", "手袋", "背囊",
        "皮具", "帽", "頸巾", "手套", "皮帶",
        "clothing", "clothes",
        "sneakers", "handbag", "backpack", "jacket",
        "jeans", "t-shirt", "dress", "shoes", "scarf",
        "gloves"
    ]

    /// Round47：美妝護膚按性質歸「美容」（化妝品護
    /// 膚品香水口紅粉底面膜防曬、美容院理髮髮型屋
    /// 美甲店），唔跌去購物／其他；莎莎屈臣氏萬寧
    /// 裸名照舊跟既有慣例歸購物，明講買香水護膚品
    /// 先按性質歸美容。裸 foundation 唔入表——慈善
    /// 基金會唔係粉底。
    private static let shoppingBeautyKeywords = [
        "化妝品", "護膚品", "護膚", "香水", "口紅",
        "唇膏", "粉底", "面膜", "防曬霜", "防曬",
        "眼影", "睫毛膏", "指甲油", "洗面奶",
        "爽膚水", "面霜", "身體乳", "潤手霜",
        "髮膜", "美容院", "理髮店", "髮型屋",
        "美甲店", "cosmetics", "skincare",
        "perfume", "lipstick", "sunscreen", "makeup",
        "nail polish",
        // Round49：美妝護膚產品補齊（精華卸妝潔面
        // 磨砂眼霜乳液化妝水、眉筆眼線腮紅遮瑕蜜
        // 粉粉餅唇釉潤唇膏、髮油定型噴霧染髮劑美
        // 甲用品），莎莎屈臣氏明講買呢啲按性質歸
        // 美容，唔跌去購物。裸「精華」靠 shoppingKind
        // 排除精華片段／精華遊；洗頭水沐浴露照舊
        // 超市日用品，唔入呢度。
        "精華液", "精華素", "精華", "卸妝水",
        "卸妝油", "卸妝", "潔面乳", "潔面",
        "磨砂膏", "磨砂", "眼霜", "乳液",
        "化妝水", "眉筆", "眼線筆", "眼線",
        "睫毛液", "腮紅", "胭脂", "遮瑕",
        "蜜粉", "散粉", "氣墊粉底", "粉餅",
        "唇釉", "唇彩", "護唇膏", "潤唇膏",
        "髮油", "造型噴霧", "定型噴霧", "染髮劑",
        "美甲用品", "美妝蛋", "化妝掃", "化妝刷",
        "serum", "cleanser", "toner", "moisturizer",
        "eyeliner", "mascara", "blush", "concealer"
    ]
        // Round49：美容品牌（Sephora 資生堂 Dior
        // Beauty 專櫃）明講品牌按性質歸美容，唔俾
        // 購物預檢入面嘅 Chanel／Dior 裸名搶做購
        // 物；買衫手袋照舊服飾（shoppingCategory
        // 服飾行先）。
        + beautyBrandKeywords

    /// Round47：零售營運開支係雜費，唔係自己買嘢
    /// ——零售店／店舖／商舖／專櫃／商場租金、零售
    /// ／店舖／商場／百貨公司人工跟營運開支慣例歸
    /// 雜費。入貨檔租照舊跟 Round32 副業，唔入呢度。
    private static let shoppingBusinessKeywords = [
        "零售店租金", "店舖租金", "商舖租金",
        "專櫃租金", "商場租金", "百貨公司租金",
        "零售人工", "店舖人工", "商場人工",
        "百貨公司人工", "專櫃人工", "零售店牌照",
        "商舖牌照", "retail rent", "store rent",
        "shop rent"
    ]
        // Round49：美容院髮廊租金人工係雜費，唔俾
        // 購物預檢入面嘅美容院／美甲店字眼搶做美
        // 容支出（shoppingCategory 營運雜費行先）。
        + beautyBusinessKeywords

    /// Round47：購物網購退貨退款、品牌退款、訂單商
    /// 戶退款係收入，跟返開支分類（購物／服飾／美
    /// 容），唔當薪金。裸「退貨」入表——退貨簡寫冇
    /// 方向詞都係退款收入；退貨費係支出，喺
    /// shoppingKind 先判。以前「購物退款 HKD 299」
    /// 「退貨 HKD 299」裸簡寫變轉賬待確認，購物退
    /// 款／退貨全 repo 零命中。
    private static let shoppingIncomeKeywords = [
        "購物退款", "購物退回", "網購退款",
        "網購退回", "淘寶退款", "天貓退款",
        "京東退款", "拼多多退款", "hktvmall退款",
        "amazon退款",
        // GH326：英文品牌＋退回複合詞之前冇入表，
        // 而品牌字界判斷將中文當 letter，「hktvmall
        // 退回」中唔到裸 hktvmall 品牌，俾已知消費
        // 商戶判做支出。複合詞唔係全 ASCII，contains
        // 直接中到，退回照判收入（跟 hktvmall退款）。
        "hktvmall退回", "amazon退回", "崇光退款", "豐澤退款",
        "百老匯退款", "莎莎退款", "屈臣氏退款",
        "萬寧退款", "宜家退款", "退貨退款",
        "退貨退回", "訂單退款", "商戶退款",
        "服飾退款", "買衫退款", "化妝品退款",
        "護膚品退款", "電器退款", "傢俬退款",
        "手袋退款", "波鞋退款", "退貨",
        // Round48 compile sweep 修 Round47：購物／網
        // 購／品牌回贈同買衫化妝品電器退回以前冇入
        // 表，裸簡寫俾購物／買衫支出字眼判做支出。
        "購物回贈", "網購回贈", "淘寶回贈",
        "崇光回贈", "豐澤回贈", "莎莎回贈",
        "買衫回贈", "化妝品回贈", "電器回贈",
        "退貨回贈", "訂單回贈", "買衫退回",
        "化妝品退回", "電器退回", "手袋退回",
        "波鞋退回", "服飾退回", "傢俬退回",
        "京東退回", "天貓退回", "拼多多退回",
        "宜家退回", "屈臣氏退回", "萬寧退回",
        "訂單退回", "商戶退回",
        // Round50 compile sweep：美容品牌／美容院
        // 香水回贈退回係美容收入，唔俾購物預檢入面
        // 嘅品牌美容院字眼判做購物支出（shoppingKind
        // 排喺 beautyKind 之前；分類靠 shoppingBeauty
        // 字眼照歸美容，唔入裸美容退款免跌做購物）。
        "香水回贈", "護膚品回贈", "精華回贈",
        "面膜回贈", "sephora回贈", "sephora退回",
        "資生堂回贈", "資生堂退回", "雅詩蘭黛回贈",
        "美容院回贈", "美容院退回", "髮型屋退款",
        "shopping refund", "online shopping refund",
        "return refund", "department store refund",
        "clothing refund", "cosmetics refund",
        "electronics refund"
    ]

    /// Round47：購物服飾置裝津貼同售貨員店員零售員
    /// 工薪金係收入，歸「薪金」；shoppingKind 排
    /// 除，classify 另外認返薪金。以前購物津貼／售
    /// 貨員薪金全 repo 零命中，入賬跌做其他。
    private static let shoppingSalaryKeywords = [
        "購物津貼", "服飾津貼", "置裝津貼",
        "售貨員薪金", "店員薪金", "零售員工薪金",
        "商場員工薪金", "百貨公司薪金", "崇光薪金",
        "豐澤薪金", "莎莎薪金", "屈臣氏薪金",
        "萬寧薪金", "宜家薪金",
        // Round48 compile sweep 修 Round47：品牌工資
        // ／收入／佣金／獎金同購物補貼以前冇入表，
        // 俾品牌字眼判做購物支出（跟 Round47 修中電
        // 工資一樣）。人工係僱主營運開支，照舊雜費。
        "崇光工資", "京東工資", "淘寶工資",
        "莎莎工資", "豐澤工資", "宜家工資",
        "百貨公司工資", "商場工資", "零售工資",
        "崇光收入", "京東收入", "淘寶收入",
        "莎莎收入", "豐澤收入", "售貨員收入",
        "店員收入", "零售收入", "售貨員佣金",
        "店員佣金", "零售佣金", "崇光佣金",
        "售貨員獎金", "店員獎金", "崇光獎金",
        "購物補貼", "服飾補貼",
        // Round58 sweep 修 Round57：零售／便利店品牌
        // ＋薪金工資複合詞以前俾裸品牌判做購物支出。
        "屈臣氏工資", "萬寧工資", "京東薪金",
        "淘寶薪金", "屈臣氏收入", "萬寧收入",
        "宜家收入", "便利店薪金", "便利店工資",
        "7-eleven薪金", "7-eleven工資",
        "shopping allowance",
        "clothing allowance", "salesperson salary",
        "retail salary", "shop assistant salary"
    ]

    private static let shoppingExpenseAllKeywords =
        shoppingBrandKeywords + shoppingExpenseKeywords
        + shoppingClothingKeywords
        + shoppingBeautyKeywords
        + shoppingBusinessKeywords

    private static let shoppingCategoryKeywords =
        shoppingExpenseAllKeywords
        + shoppingIncomeKeywords

    /// Round47：購物訊息方向種類。
    private enum ShoppingKind {
        case expense, income
    }

    /// 判斷訊息係邊種購物交易，唔係回 nil。買家角
    /// 度：品牌名購物網購買衫化妝品裸簡寫係俾出去
    /// 嘅錢；退貨退款跟返開支分類。餐飲買餸交通水
    /// 電健身興趣醫療育兒裝修搬屋婚喪學校外傭寵物
    /// 機票酒店保險捐款入貨副業投資訂閱戲院門票交
    /// 稅貸款分期律師簽證院舍管理費差餉按揭緊急基
    /// 金、購物津貼售貨員薪金（薪金）、信用卡還款
    /// 全部唔入。商戶名優先：惠康買衫、星巴克買咖
    /// 啡豆照跟商戶表；商戶名本身係購物品牌嗰陣唔
    /// 俾零售排除搶走。實付複合詞贏退款收入詞；退
    /// 貨費支出贏裸退貨收入詞；退款複合詞贏裸購物
    /// 支出詞。商戶收到購物入賬係商戶收入，冇付款
    /// 字眼判做收入，分類嗰陣 allowSupplierIncome
    /// 照跟性質。
    private static func shoppingKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> ShoppingKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "捐贈", "義賣", "慈善",
                               "donation", "donate",
                               "保險", "保費", "人壽",
                               "婚禮", "婚宴", "婚戒", "結婚",
                               "禮金", "人情", "帛金", "喪禮",
                               "殯儀", "學校", "校服", "校鞋",
                               "學費", "課程", "補習", "書店",
                               "誠品", "文具", "教科書",
                               "外傭", "家傭", "工人姐姐",
                               "寵物", "貓糧", "狗糧", "獸醫",
                               "機票", "航班", "酒店", "旅行團",
                               "健身月費", "瑜伽堂", "普拉提堂",
                               "私人教練", "康文署", "工作坊",
                               "興趣堂", "鋼琴堂", "營地費",
                               "醫院", "診所", "藥房", "牙醫",
                               "中醫", "物理治療", "藥物",
                               "疫苗", "體檢", "奶粉", "尿片",
                               "嬰兒", "童裝", "陪月", "託嬰",
                               "裝修", "泥水", "油漆工程",
                               "水電工程", "冷氣安裝", "訂造",
                               "搬屋", "迷你倉", "租金按金",
                               "按金退回", "入貨", "檔租",
                               "代購收入", "團購", "寄賣",
                               "二手賣出", "副業", "股票",
                               // GH343：賣出／轉賣收入係副業
                               // 薪金，唔俾 Carousell 購物商戶
                               // 名搶做購物（以前排除表只有
                               // 「二手賣出／副業」，「Carousell
                               // 賣出收入」冇中排除，classify
                               // 購物預檢行先過副業預檢）。
                               "賣出收入", "轉賣收入",
                               "轉售收入", "二手收入",
                               "carousell收入", "旋轉拍賣收入",
                               // GH347：出租相機／器材收入係
                               // Round32 副業薪金，唔俾相機
                               // 購物字眼搶做購物（購物預檢
                               // 行先過副業預檢）。
                               "出租相機收入", "出租器材收入",
                               "廣告收益", "直播打賞",
                               // GH353：傢俬搬運／棄置傢俬係
                               // Round33 搬屋家居，唔俾裸「傢俬」
                               // 購物字眼搶做購物（購物預檢行先
                               // 過搬屋預檢，run353 Round33 紅）。
                               // 只排搬運／棄置複合詞，買傢俬／
                               // 訂造傢俬照舊購物。
                               "傢俬搬運", "搬傢俬", "棄置傢俬",
                               "傢俬棄置", "清走傢俬", "吊傢俬",
                               "搬運費", "搬運公司", "搬運服務",
                               "基金", "投資", "股息",
                               "強積金", "訂閱", "netflix",
                               "spotify", "apple.com/bill",
                               // Round55：Amazon Prime／
                               // PS Plus／Game Pass／雲端
                               // 軟件訂閱唔俾購物品牌字眼
                               // （amazon／nintendo）搶做
                               // 購物，歸訂閱。
                               "amazon prime", "prime video",
                               "ps plus", "playstation plus",
                               "game pass", "switch online",
                               "icloud", "google one",
                               "microsoft 365", "chatgpt",
                               "notion", "canva", "adobe",
                               "dropbox", "patreon",
                               "apple music", "youtube premium",
                               "disney+", "hbo max", "mytvsuper",
                               "now tv", "戲院", "院線",
                               "精華片段", "精華遊", "磨砂玻璃",
                               "磨砂紙", "遺體化妝", "新娘化妝",
                               "broadway circuit", "電影",
                               "門票", "演唱會", "海洋公園",
                               "迪士尼", "交稅", "稅款",
                               "貸款", "分期付款", "信用卡分期",
                               "律師", "訴訟", "簽證", "移民",
                               "護照", "院舍", "護老",
                               "維修", "褥瘡", "護理床",
                               "扶手", "管理費", "差餉", "按揭",
                               "供樓", "交租", "緊急基金",
                               "餐費", "外賣", "餐廳",
                               "茶餐廳", "酒樓", "咖啡",
                               "奶茶", "麵包", "蛋糕",
                               "超市", "街市", "菜檔", "買餸",
                               "百佳", "惠康", "一田",
                               "便利店", "7-eleven", "車費",
                               "月票", "港鐵", "巴士", "小巴",
                               "電車", "渡輪", "的士",
                               "停車場", "泊車", "隧道費",
                               "油站", "電費", "水費", "煤氣費",
                               "寬頻", "電話費", "手機月費",
                               "上網費", "漫遊費", "中電",
                               "港燈", "水務署", "school shoes"]
                       + shoppingSalaryKeywords
                       // Round49：美容津貼／美容師工資係
                       // 薪金，唔俾購物預檢入面嘅美容院／
                       // Sephora 字眼搶做美容支出。
                       + beautySalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "菜檔", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "誠品", "書店", "星巴克",
                               "麥當勞", "大家樂", "大快活",
                               "茶餐廳", "餐廳", "酒樓",
                               "咖啡", "藥房", "醫院", "診所",
                               "學校", "幼稚園", "健身中心",
                               "港鐵", "九巴", "城巴", "中電",
                               "港燈", "水務署", "香港寬頻",
                               "數碼通", "中國移動", "香港電訊",
                               "煤氣公司"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, shoppingBrandKeywords
                   + shoppingExpenseKeywords
                   + shoppingClothingKeywords
                   + shoppingBeautyKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "購物實付", "網購實付", "實付購物",
               "服飾實付", "電器實付"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsAny(lower, ["退貨費", "退貨運費", "換貨費"]),
           !containsAny(lower, ["退款", "退回", "refund"]) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, shoppingIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "refund"]),
           containsInsuranceKeyword(
               lower, shoppingBrandKeywords
                   + shoppingExpenseKeywords
                   + shoppingClothingKeywords
                   + shoppingBeautyKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, shoppingExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round47：分類按性質分——零售租金人工雜費、
    /// 買衫衫褲鞋襪手袋服飾、化妝品護膚品香水美容
    /// 院美容，其餘百貨商場網購電器傢俬一律購物。
    private static func shoppingCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard shoppingKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, shoppingBusinessKeywords) {
            return .misc
        }
        if containsInsuranceKeyword(
            lower, shoppingClothingKeywords) {
            return .clothing
        }
        if containsInsuranceKeyword(
            lower, shoppingBeautyKeywords) {
            return .beauty
        }
        return .shopping
    }


    /// Round48：香港娛樂品牌／場館／售票（百老匯院
    /// 線嘉禾英皇 MCL 影藝高先戲院、城市售票網快達
    /// 票、紅館亞博啟德體育園西九戲曲中心文化中
    /// 心、迪士尼海洋公園主題公園、Neway Red MR
    /// 卡拉 OK、Steam PlayStation、馬會六合彩、
    /// 故宮 M+ 藝術館科學館博物館）。以前電影票／
    /// 音樂劇／歌劇／劇院／主題公園／機舖／課金／
    /// 麻雀／投注／戲院退款／娛樂津貼全 repo 零命
    /// 中，裸「電影票 HKD 120」「主題公園 HKD
    /// 699」「課金 HKD 648」未知商戶＋其他＋轉賬
    /// 待確認。百老匯電器、英皇珠寶、任天堂遊戲
    /// 機購物、Netflix 串流訂閱、直播打賞副業收
    /// 入喺 entertainmentKind 排除或者按性質分。
    /// 英文品牌用字界判斷，mcl／ktv 唔會子字串亂
    /// 中；唔入裸 max／viu／apple，太易誤中。
    private static let entertainmentBrandKeywords = [
        "百老匯院線", "嘉禾院線", "嘉禾戲院",
        "英皇戲院", "mcl戲院", "影藝戲院",
        "高先電影院", "高先戲院", "圓方戲院",
        "premiere elements", "broadway circuit",
        "golden harvest", "emperor cinemas",
        "mcl cinemas", "cinema city",
        "城市售票網", "urbtix", "快達票",
        "hk ticketing", "hkticketing",
        "ticketflap", "klook", "kkday",
        "香港體育館", "紅館", "亞洲國際博覽館",
        "亞博館", "啟德體育園", "西九文化區",
        "戲曲中心", "香港文化中心", "葵青劇院",
        "沙田大會堂", "屯門大會堂", "元朗劇院",
        "香港管弦樂團", "港樂", "香港中樂團",
        "香港芭蕾舞團", "香港話劇團", "中英劇團",
        "香港迪士尼樂園", "迪士尼樂園", "迪士尼",
        "海洋公園", "ocean park", "disneyland",
        "hong kong disneyland", "主題公園",
        "水上樂園", "昂坪360", "天際100",
        "杜莎夫人蠟像館", "蠟像館",
        "neway", "red mr", "卡拉ok",
        "steam", "playstation",
        "香港賽馬會", "馬會", "hkjc", "六合彩",
        "香港故宮文化博物館", "故宮文化博物館",
        "m+博物館", "香港藝術館", "香港科學館",
        "香港歷史博物館", "香港太空館",
        "cinema", "cinemas"
    ]

    /// Round48：娛樂開支泛稱（娛樂戲飛電影票睇
    /// 戲、演唱會音樂會演奏會音樂劇話劇舞台劇歌劇
    /// 芭蕾、門票入場費樂園年票、唱 K 包廂、機舖
    /// 打機手遊課金遊戲點數、桌遊密室劇本殺 VR 卡
    /// 丁車摩天輪、打麻雀桌球保齡溜冰、展覽博物館
    /// 藝術展動漫節、投注賽馬足球博彩六合彩），唔
    /// 開新分類，一律歸「娛樂」。以前電影票／音樂
    /// 劇／主題公園門票／課金／打麻雀分類表冇，裸
    /// 簡寫跌做其他。裸「遊戲」唔入表——遊戲機購
    /// 物；裸「打賞」唔入——直播打賞係副業收入；
    /// 裸「票」唔入——車票船票機票各跟原本慣例。
    private static let entertainmentExpenseKeywords = [
        "娛樂開支", "娛樂支出", "娛樂", "戲飛",
        "電影票", "電影", "睇戲", "看電影",
        "戲院門票", "戲院", "影院", "電影院",
        "演唱會門票", "演唱會", "音樂會門票",
        "音樂會", "演奏會門票", "演奏會",
        "音樂劇", "話劇門票", "話劇", "舞台劇",
        "歌劇", "芭蕾舞表演", "芭蕾舞劇",
        "劇院", "門票", "入場費", "入場券",
        "主題公園門票", "樂園門票", "樂園年票",
        "迪士尼年票", "海洋公園年票",
        "唱k", "唱ktv", "去ktv", "ktv店",
        "ktv房", "ktv包廂", "包廂費", "ktv",
        "機舖", "遊戲中心", "打機", "電子遊戲",
        "手機遊戲", "手遊課金", "遊戲課金",
        "課金", "遊戲點數", "點數卡",
        "桌遊cafe", "桌遊", "密室逃脫",
        "劇本殺", "vr體驗", "虛擬實境體驗",
        "卡丁車", "碰碰車", "摩天輪", "旋轉木馬",
        "夾公仔", "扭蛋機", "彈珠機",
        "打麻雀", "麻雀館", "桌球", "保齡球",
        "溜冰", "展覽門票", "展覽", "博物館門票",
        "博物館", "藝術館", "藝術展", "動漫節",
        "電玩展", "投注", "賽馬投注", "賽馬",
        "足球博彩", "籃球博彩", "六合彩投注",
        "買六合彩", "跑馬", "賭波", "賭馬",
        "entertainment", "movie ticket",
        "movie", "movies", "concert ticket",
        "concert", "musical", "theatre",
        "theater", "opera", "ballet",
        "theme park", "karaoke", "arcade",
        "in-game purchase", "game top-up",
        "exhibition", "museum"
    ]

    /// Round48：串流影視音樂按性質歸「訂閱」（跟
    /// Netflix／Spotify 既有慣例），唔跌去娛樂／
    /// 其他；戲院睇戲先係娛樂。裸 viu／max 唔入
    /// 表，太易誤中其他意思。
    private static let entertainmentSubscriptionKeywords = [
        "netflix", "disney+", "disneyplus",
        "now tv", "nowtv", "mytvsuper",
        "viu premium", "hbo max", "prime video",
        "apple tv+", "appletv+", "spotify",
        "youtube premium", "kkbox", "joox",
        "apple.com/bill", "串流訂閱", "影視訂閱",
        "音樂串流", "電視訂閱", "寬頻電視",
        "netflix月費", "串流月費", "影視月費",
        // Round55：遊戲會員／Apple Music／創作者
        // 訂閱按性質歸訂閱，唔俾 PlayStation 品牌
        // 字眼搶做娛樂。
        "ps plus", "playstation plus",
        "xbox game pass", "game pass",
        "nintendo switch online", "switch online",
        "apple music", "youtube music",
        "amazon prime", "patreon", "twitch訂閱"
    ]

    /// Round48：周邊紀念品實體遊戲按性質歸「購
    /// 物」，唔跌去娛樂；明講門票入場先歸娛樂。迪
    /// 士尼紀念品／演唱會周邊以前俾品牌字眼判娛
    /// 樂，買嘢同入場分唔開。
    private static let entertainmentShoppingKeywords = [
        // Round49 compile sweep 修 Round48：裸「周
        // 邊」入表——以前「周邊退款」冇中任何購物
        // 字眼，entertainmentCategory 跌返娛樂，
        // 同 Round48 測試預期購物唔符。
        "演唱會周邊", "電影周邊", "周邊商品",
        "周邊",
        "迪士尼紀念品", "主題公園紀念品",
        "海洋公園紀念品", "紀念品", "遊戲機",
        "遊戲光碟", "遊戲卡帶", "實體遊戲",
        "扭蛋"
    ]

    /// Round48：娛樂場所營運開支係雜費，唔係自己
    /// 入場——戲院劇院 KTV 機舖租金人工牌照跟營
    /// 運開支慣例歸雜費。入貨檔租照舊跟 Round32
    /// 副業，唔入呢度。
    private static let entertainmentBusinessKeywords = [
        "戲院租金", "劇院租金", "ktv租金",
        "機舖租金", "娛樂場所租金",
        "戲院人工", "劇院人工", "ktv人工",
        "機舖人工", "戲院牌照", "娛樂牌照",
        "放映牌照", "cinema rent", "theatre rent"
    ]

    /// Round48：戲飛演唱會門票主題公園 KTV 課金
    /// 退款、中獎派彩係收入，跟返開支分類（娛樂
    /// ／訂閱／購物），唔當薪金。以前「戲院退款
    /// HKD 240」「演唱會退款 HKD 880」裸簡寫變
    /// 轉賬待確認，戲院退款全 repo 零命中。裸「退
    /// 票」唔入表——退票係支票退票失敗字眼。
    private static let entertainmentIncomeKeywords = [
        "娛樂退款", "娛樂退回", "戲飛退款",
        "電影票退款", "戲院退款", "演唱會退款",
        "演唱會退回", "音樂會退款", "音樂劇退款",
        "話劇退款", "門票退款", "門票退回",
        "主題公園退款", "迪士尼退款",
        "海洋公園退款", "ktv退款", "唱k退款",
        "課金退款", "遊戲退款", "展覽退款",
        "博物館退款", "投注退款", "netflix退款",
        "串流訂閱退款", "周邊退款", "紀念品退款",
        // Round49 compile sweep 修 Round48：娛樂／
        // 戲飛／演唱會回贈同戲飛戲院主題公園課金
        // 退回以前冇入表，裸簡寫俾娛樂支出字眼判
        // 做支出（跟 Round48 修購物回贈退回一樣）。
        "娛樂回贈", "戲飛回贈", "演唱會回贈",
        "門票回贈", "戲院回贈", "主題公園回贈",
        "迪士尼回贈", "課金回贈", "netflix回贈",
        "串流回贈", "周邊回贈", "紀念品回贈",
        "戲飛退回", "電影票退回", "戲院退回",
        "音樂會退回", "話劇退回", "主題公園退回",
        "迪士尼退回", "海洋公園退回", "ktv退回",
        "唱k退回", "課金退回", "遊戲退回",
        "展覽退回", "博物館退回", "投注退回",
        "netflix退回", "串流訂閱退回",
        "周邊退回", "紀念品退回",
        "六合彩中獎", "中獎獎金", "賽馬派彩",
        "投注派彩", "派彩",
        "entertainment refund", "movie ticket refund",
        "concert refund", "theme park refund",
        "karaoke refund", "機舖退回",
        // Round55 sweep 修 Round54：Klook／KKday
        // 回贈退回以前俾 entertainmentKind 品牌
        // 字眼判做支出（跟門票回贈一樣係收入）。
        "klook回贈", "klook退回",
        "kkday回贈", "kkday退回",
        "klook退款", "kkday退款"
    ]

    /// Round48：娛樂津貼同售票員戲院主題公園員工
    /// 演員歌手主播薪金係收入，歸「薪金」；
    /// entertainmentKind 排除，classify 另外認返
    /// 薪金。以前娛樂津貼／售票員薪金全 repo 零命
    /// 中，入賬跌做其他。直播打賞收入照舊副業薪
    /// 金，唔入呢度。
    private static let entertainmentSalaryKeywords = [
        "娛樂津貼", "售票員薪金", "戲院員工薪金",
        "戲院薪金", "主題公園員工薪金",
        "迪士尼員工薪金", "海洋公園員工薪金",
        "演員薪金", "歌手薪金", "表演者薪金",
        // Round49 compile sweep 修 Round48：品牌工
        // 資／收入／佣金／獎金同娛樂補貼以前冇入
        // 表，俾品牌字眼判做娛樂支出（跟 Round48
        // 修崇光工資一樣）。人工係僱主營運開支，照
        // 舊雜費。
        "英皇戲院工資", "嘉禾工資", "迪士尼工資",
        "海洋公園工資", "主題公園工資", "戲院工資",
        "演唱會工資", "售票員收入", "戲院收入",
        "迪士尼收入", "海洋公園收入", "演員收入",
        "歌手收入", "表演者收入", "售票員佣金",
        "演員佣金", "售票員獎金", "演員獎金",
        "娛樂補貼",
        "主播薪金", "entertainment allowance",
        "cinema salary", "box office salary",
        "ktv工資", "neway工資", "英皇戲院收入",
        "演唱會收入", "主播收入", "歌手佣金",
        "主播佣金", "戲院佣金", "歌手獎金",
        "戲飛補貼", "演唱會補貼",
        // Round55 sweep 修 Round54：Klook／KKday
        // 工資佣金獎金收入以前俾品牌字眼判做娛
        // 樂支出（travelSalaryKeywords 同步入
        // 表，唔俾 travelKind 再搶返）。
        "klook工資", "klook佣金",
        "klook獎金", "klook收入",
        "kkday工資", "kkday佣金",
        "kkday獎金", "kkday收入"
    ]

    private static let entertainmentExpenseAllKeywords =
        entertainmentBrandKeywords
        + entertainmentExpenseKeywords
        + entertainmentSubscriptionKeywords
        + entertainmentShoppingKeywords
        + entertainmentBusinessKeywords

    private static let entertainmentCategoryKeywords =
        entertainmentExpenseAllKeywords
        + entertainmentIncomeKeywords

    /// Round48：娛樂訊息方向種類。
    private enum EntertainmentKind {
        case expense, income
    }

    /// 判斷訊息係邊種娛樂交易，唔係回 nil。觀眾
    /// 角度：品牌場館門票演唱會主題公園 KTV 課金
    /// 裸簡寫係俾出去嘅錢；退款中獎跟返開支分
    /// 類。餐飲買餸交通水電健身興趣醫療育兒裝修
    /// 學校外傭寵物機票酒店保險捐款入貨副業投資
    /// 軟件訂閱交稅貸款律師簽證院舍管理費差餉按
    /// 揭、娛樂津貼售票員薪金（薪金）、直播打賞
    /// （副業收入）、信用卡還款全部唔入。商戶名
    /// 優先：惠康買戲飛、星巴克買演唱會門票照跟
    /// 商戶表；商戶名本身係娛樂品牌嗰陣唔俾零售
    /// 排除搶走。實付複合詞贏退款收入詞；退款複
    /// 合詞贏裸娛樂支出詞。場館收到門票入賬係供
    /// 應商收入，冇付款字眼判做收入，分類嗰陣
    /// allowSupplierIncome 照跟性質。
    private static func entertainmentKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> EntertainmentKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "捐贈", "義賣", "慈善",
                               "donation", "donate",
                               "保險", "保費", "人壽",
                               "婚禮", "婚宴", "婚戒", "結婚",
                               "禮金", "人情", "帛金", "喪禮",
                               "殯儀", "學校", "校服", "校鞋",
                               "學費", "課程", "補習", "書店",
                               "誠品", "文具", "教科書",
                               "興趣班", "鋼琴堂", "結他堂",
                               "工作坊", "書展", "圖書館",
                               "外傭", "家傭", "工人姐姐",
                               "寵物", "貓糧", "狗糧", "獸醫",
                               "機票", "航班", "酒店", "旅行團",
                               "健身月費", "健身中心", "瑜伽堂",
                               "普拉提堂", "私人教練", "康文署",
                               "醫院", "診所", "藥房", "牙醫",
                               "中醫", "物理治療", "藥物",
                               "疫苗", "體檢", "奶粉", "尿片",
                               "嬰兒", "童裝", "陪月", "託嬰",
                               "兒童", "幼稚園",
                               "裝修", "泥水", "油漆工程",
                               "水電工程", "冷氣安裝", "訂造",
                               "搬屋", "迷你倉", "租金按金",
                               "按金退回", "入貨", "檔租",
                               "代購收入", "團購", "寄賣",
                               "二手賣出", "副業", "直播打賞",
                               "打賞收入", "股票",
                               "基金", "投資", "股息",
                               "強積金", "軟件訂閱", "軟體訂閱",
                               "icloud", "chatgpt", "canva",
                               "figma", "notion", "microsoft",
                               "adobe", "openai",
                               "交稅", "稅款",
                               "貸款", "分期付款", "信用卡分期",
                               "律師", "訴訟", "簽證", "移民",
                               "護照", "院舍", "護老",
                               "管理費", "差餉", "按揭",
                               "供樓", "交租", "緊急基金",
                               "餐費", "外賣", "餐廳",
                               "茶餐廳", "酒樓", "咖啡",
                               "奶茶", "麵包", "蛋糕",
                               "超市", "街市", "菜檔", "買餸",
                               "百佳", "惠康", "一田",
                               "便利店", "7-eleven", "車費",
                               "月票", "港鐵", "巴士", "小巴",
                               "電車", "渡輪", "的士",
                               "停車場", "泊車", "隧道費",
                               "油站", "電費", "水費", "煤氣費",
                               "寬頻費", "電話費", "手機月費",
                               "上網費", "漫遊費", "中電",
                               "港燈", "水務署", "英皇珠寶",
                               "健身用品", "運動鞋", "瑜伽墊",
                               "樂器", "買鋼琴", "school shoes"]
                       + entertainmentSalaryKeywords
                       // CI356：Netflix工資／收入係薪金，唔俾
                       // 串流訂閱分類搶走。
                       + subscriptionSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "菜檔", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "誠品", "書店", "星巴克",
                               "麥當勞", "大家樂", "大快活",
                               "茶餐廳", "餐廳", "酒樓",
                               "咖啡", "藥房", "醫院", "診所",
                               "學校", "幼稚園", "健身中心",
                               "港鐵", "九巴", "城巴", "中電",
                               "港燈", "水務署", "香港寬頻",
                               "數碼通", "中國移動", "香港電訊",
                               "煤氣公司", "豐澤", "百老匯",
                               "屈臣氏", "萬寧", "莎莎",
                               "淘寶", "京東", "崇光"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, entertainmentBrandKeywords
                   + entertainmentExpenseKeywords
                   + entertainmentSubscriptionKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "娛樂實付", "門票實付", "戲飛實付",
               "演唱會實付", "實付門票"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, entertainmentIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "refund"]),
           containsInsuranceKeyword(
               lower, entertainmentBrandKeywords
                   + entertainmentExpenseKeywords
                   + entertainmentSubscriptionKeywords
                   + entertainmentShoppingKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, entertainmentExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round48：分類按性質分——娛樂場所租金人工
    /// 雜費、串流影視音樂訂閱、周邊紀念品實體遊戲
    /// 購物，其餘戲院演唱會主題公園 KTV 機舖課金
    /// 投注一律娛樂。
    private static func entertainmentCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard entertainmentKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, entertainmentBusinessKeywords) {
            return .misc
        }
        if containsInsuranceKeyword(
            lower, entertainmentSubscriptionKeywords) {
            return .subscription
        }
        if containsInsuranceKeyword(
            lower, entertainmentShoppingKeywords),
           !containsAny(lower, ["門票", "入場", "年票"]) {
            return .shopping
        }
        return .entertainment
    }


    /// Round49：香港美容品牌（Sephora、資生堂
    /// Shiseido SK-II、雅詩蘭黛 Estée Lauder、蘭
    /// 蔻 Lancôme、植村秀、歐萊雅、妮維雅、玉蘭
    /// 油 Olay、曼秀雷敦、Innisfree Laneige 雪花
    /// 秀、契爾氏 Kiehl's、嬌韻詩 Clarins、倩碧
    /// Clinique、碧歐泉、悅木之源、NARS、Bobbi
    /// Brown、Make Up For Ever、3CE Canmake
    /// Cezanne、Dior/Chanel/YSL Beauty 專櫃複合
    /// 詞）。以前 Sephora／資生堂／雅詩蘭黛全
    /// repo 零命中，裸「Sephora HKD 680」未知商
    /// 戶＋其他＋轉賬待確認。莎莎卓悅卡萊美屈臣
    /// 氏萬寧裸名照舊跟 Round47 慣例歸購物，明講
    /// 買香水精華先按性質歸美容；Chanel／Dior 裸
    /// 名照舊購物（手袋時裝），只認 Beauty 複合
    /// 詞。英文品牌用字界判斷，mac／benefit／
    /// origins 裸名唔入表，太易誤中其他意思。
    private static let beautyBrandKeywords = [
        "sephora", "資生堂", "shiseido", "sk-ii",
        "雅詩蘭黛", "estee lauder", "estée lauder",
        "蘭蔻", "lancome", "lancôme", "植村秀",
        "shu uemura", "歐萊雅", "l'oreal",
        "l'oréal", "妮維雅", "nivea", "玉蘭油",
        "olay", "曼秀雷敦", "mentholatum",
        "innisfree", "悅詩風吟", "laneige", "蘭芝",
        "sulwhasoo", "雪花秀", "契爾氏", "kiehl's",
        "科顏氏", "嬌韻詩", "clarins", "倩碧",
        "clinique", "碧歐泉", "biotherm",
        "悅木之源", "品木宣言", "nars",
        "bobbi brown", "芭比波朗",
        "make up for ever", "玫珂菲",
        "benefit cosmetics", "貝玲妃",
        "urban decay", "衰敗城市", "3ce",
        "romand", "rom&nd", "peripera",
        "canmake", "cezanne", "etude", "愛麗小屋",
        "dior beauty", "chanel beauty",
        "ysl beauty", "armani beauty",
        "tom ford beauty", "mac cosmetics",
        "la mer", "海藍之謎", "la prairie",
        "萊珀妮", "馥蕾詩", "loccitane",
        "l'occitane", "歐舒丹", "the body shop",
        "美體小舖", "露舒詩"
    ]

    /// Round49：美容開支泛稱（美容美容院美容療程
    /// facial 做 facial、剪髮洗剪吹染髮電髮焗油
    /// 護髮髮型屋髮廊理髮、美甲修甲 gel 甲種睫毛
    /// 美睫紋眉霧眉、脫毛激光脫毛、化妝美妝護膚
    /// 化妝品香水精華面膜、纖體瘦身水療足浴、醫
    /// 美微整形肉毒桿菌玻尿酸皮秒激光水光針、紋
    /// 身穿耳、美容套票預付套票），唔開新分類，
    /// 一律歸「美容」。以前剪髮／染髮／美容療程
    /// ／種睫毛／紋眉／激光脫毛全 repo 零命中，
    /// 裸「剪髮 HKD 220」「facial HKD 680」未知
    /// 商戶＋轉賬待確認。裸「按摩」唔入表——曼谷
    /// 按摩既有規格歸其他；洗頭水沐浴露牙膏照舊
    /// 超市日用品；針灸刮痧拔罐係醫療，唔入呢
    /// 度；新娘化妝婚禮社交、遺體化妝喪禮社交、
    /// 寵物美容雜費、汽車美容交通，喺 beautyKind
    /// 排除。裸「spa」用字界判斷，space 唔會誤
    /// 中。
    private static let beautyExpenseKeywords = [
        "美容開支", "美容支出", "美容", "美容院",
        "美容中心", "美容療程", "美容套票",
        "預付套票", "療程套票", "facial",
        "做facial", "面部護理", "皮膚護理",
        "剪髮", "洗剪吹", "洗吹", "染髮", "電髮",
        "燙髮", "焗油", "護髮療程", "髮型屋",
        "髮廊", "理髮店", "理髮", "髮型設計",
        "美髮", "barber", "hair salon",
        "haircut", "美甲店", "美甲", "修甲",
        "gel甲", "光療甲", "種睫毛", "植睫毛",
        "美睫", "紋眉", "霧眉", "飄眉", "修眉",
        "脫毛", "激光脫毛", "冰點脫毛",
        "hair removal", "化妝", "美妝", "護膚",
        "化妝品", "護膚品", "香水", "精華液",
        "精華", "面膜", "口紅", "唇膏", "粉底",
        "防曬", "卸妝", "潔面", "纖體",
        "瘦身療程", "瘦身", "水療", "足浴",
        "spa treatment", "spa", "醫美",
        "醫學美容", "微整形", "肉毒桿菌", "botox",
        "玻尿酸", "皮秒激光", "激光療程",
        "光子嫩膚", "熱瑪吉", "超聲刀", "水光針",
        "美白針", "植髮", "紋身", "穿耳",
        "耳洞", "beauty", "beauty salon",
        "nail salon", "manicure", "pedicure",
        "skincare", "cosmetics", "makeup",
        "perfume", "salon"
    ]

    /// Round49：美容場所營運開支係雜費，唔係自己
    /// 做療程——美容院髮廊美甲店租金人工牌照跟營
    /// 運開支慣例歸雜費。入貨檔租照舊跟 Round32
    /// 副業，唔入呢度。
    private static let beautyBusinessKeywords = [
        "美容院租金", "髮廊租金", "美甲店租金",
        "美容中心租金", "美容院人工", "髮廊人工",
        "美甲店人工", "美容牌照", "髮廊牌照",
        "beauty salon rent", "hair salon rent"
    ]

    /// Round49：美容剪髮 facial 美甲脫毛化妝品退
    /// 款、退回、回贈係收入，跟返開支分類（美
    /// 容），唔當薪金。以前「美容退款 HKD 680」
    /// 「剪髮退款 HKD 220」裸簡寫未知商戶，美容
    /// 退款全 repo 零命中。
    private static let beautyIncomeKeywords = [
        "美容退款", "美容退回", "美容回贈",
        "剪髮退款", "剪髮退回", "facial退款",
        "facial退回", "美容療程退款",
        "美容療程退回", "脫毛退款", "脫毛退回",
        "美甲退款", "美甲退回", "染髮退款",
        "化妝品退款", "化妝品退回", "化妝品回贈",
        "護膚品退款", "護膚品退回", "香水退款",
        "香水退回", "sephora退款", "資生堂退款",
        "美容套票退款", "療程退款", "療程退回",
        // Round50 compile sweep 修 Round49：剪髮／
        // facial／美甲／脫毛／香水回贈同品牌回贈退
        // 回以前冇入表，裸簡寫俾美容支出字眼判做支
        // 出（跟 Round49 修娛樂回贈退回一樣）；美容
        // 院髮廊醫美退款、紋眉種睫毛化妝美妝護膚精
        // 華面膜退款同理補齊。
        "剪髮回贈", "facial回贈", "美甲回贈",
        "脫毛回贈", "染髮回贈", "染髮退回",
        "護膚品回贈", "香水回贈", "sephora回贈",
        "sephora退回", "資生堂回贈", "資生堂退回",
        "雅詩蘭黛退款", "雅詩蘭黛回贈",
        "雅詩蘭黛退回", "蘭蔻退款", "蘭蔻回贈",
        "植村秀退款", "歐萊雅退款",
        "美容套票退回", "美容套票回贈",
        "療程回贈", "醫美退款", "醫美回贈",
        "醫美退回", "美容院退款", "美容院回贈",
        "美容院退回", "髮廊退款", "髮廊回贈",
        "髮廊退回", "髮型屋退款", "紋眉退款",
        "紋眉回贈", "種睫毛退款", "gel甲退款",
        "化妝退款", "化妝回贈", "美妝退款",
        "美妝回贈", "護膚退款", "護膚回贈",
        "精華退款", "精華回贈", "面膜退款",
        "面膜回贈", "口紅退款", "粉底退款",
        "纖體退款", "瘦身退款", "水療退款",
        "足浴退款", "紋身退款", "洗剪吹退款",
        "電髮退款", "焗油退款", "焗油回贈",
        // Round51 compile sweep 修 Round50：蘭蔻
        // 植村秀歐萊雅回贈退回以前冇入表。
        "蘭蔻退回", "植村秀回贈", "植村秀退回",
        "歐萊雅回贈", "歐萊雅退回",
        "beauty refund", "haircut refund",
        "facial refund", "salon refund"
    ]

    /// Round49：美容津貼同美容師髮型師化妝師美甲
    /// 師薪金工資收入佣金獎金、美容補貼係收入，
    /// 歸「薪金」；beautyKind 排除，classify 另
    /// 外認返薪金。以前美容津貼／美容師薪金全
    /// repo 零命中，入賬跌做其他／美容。
    private static let beautySalaryKeywords = [
        "美容津貼", "理髮津貼", "美容師薪金",
        "髮型師薪金", "化妝師薪金", "美甲師薪金",
        "美容院薪金", "髮廊薪金",
        "美容師工資", "髮型師工資", "化妝師工資",
        "美容院工資", "髮廊工資", "sephora工資",
        "美容師收入", "髮型師收入", "化妝師收入",
        "美甲師收入", "美容院收入", "髮廊收入",
        "美容師佣金", "髮型師佣金", "化妝師佣金",
        "美容師獎金", "髮型師獎金", "美容補貼",
        // Round50 compile sweep 修 Round49：品牌工
        // 資／收入／佣金／獎金同美甲師理髮師工資以
        // 前冇入表，俾品牌美容字眼判做美容支出（跟
        // Round49 修英皇戲院工資一樣）。人工係僱主
        // 營運開支，照舊雜費。
        "資生堂工資", "資生堂收入", "資生堂薪金",
        "雅詩蘭黛工資", "雅詩蘭黛收入",
        "蘭蔻工資", "植村秀工資", "歐萊雅工資",
        "sephora收入", "sephora薪金",
        "sephora佣金", "sephora獎金",
        "美甲師工資", "美甲師佣金", "美甲師獎金",
        "理髮師薪金", "理髮師工資", "理髮師收入",
        "美容院佣金", "美容院獎金", "髮廊佣金",
        "髮廊獎金", "化妝師獎金",
        "美容中心工資", "美容中心收入",
        "美容中心薪金", "美甲店工資", "美甲店收入",
        "髮型屋工資", "髮型屋收入",
        // Round51 compile sweep 修 Round50：品牌
        // 佣金獎金同場所薪金佣金獎金以前俾美容字
        // 眼判做美容支出。
        "資生堂佣金", "資生堂獎金",
        "雅詩蘭黛薪金", "雅詩蘭黛佣金",
        "雅詩蘭黛獎金", "蘭蔻收入", "蘭蔻薪金",
        "蘭蔻佣金", "蘭蔻獎金", "植村秀收入",
        "植村秀薪金", "歐萊雅收入", "歐萊雅薪金",
        "美容中心佣金", "美容中心獎金",
        "美甲店薪金", "美甲店佣金", "美甲店獎金",
        "髮型屋薪金", "髮型屋佣金", "髮型屋獎金",
        "beauty allowance", "hairdresser salary",
        "beautician salary", "makeup artist salary"
    ]

    private static let beautyExpenseAllKeywords =
        beautyBrandKeywords + beautyExpenseKeywords
        + beautyBusinessKeywords

    private static let beautyCategoryKeywords =
        beautyExpenseAllKeywords + beautyIncomeKeywords

    /// Round49：美容訊息方向種類。
    private enum BeautyKind {
        case expense, income
    }

    /// 判斷訊息係邊種美容交易，唔係回 nil。客人
    /// 角度：品牌美容院髮廊剪髮 facial 美甲脫毛
    /// 裸簡寫係俾出去嘅錢；退款回贈跟返開支分
    /// 類。餐飲買餸交通水電健身醫療育兒裝修學校
    /// 外傭寵物機票酒店保險捐款入貨副業投資訂閱
    /// 交稅貸款律師簽證院舍管理費差餉按揭、美容
    /// 津貼美容師薪金（薪金）、新娘化妝婚禮（社
    /// 交）、遺體化妝喪禮（社交）、寵物美容（雜
    /// 費）、汽車美容（交通）、美容課程（教育）、
    /// 信用卡還款全部唔入。商戶名優先：惠康買面
    /// 膜、星巴克買香水照跟商戶表；商戶名本身係
    /// 美容品牌嗰陣唔俾零售排除搶走。實付複合詞
    /// 贏退款收入詞；退款複合詞贏裸美容支出詞。
    /// 美容院收到療程入賬係供應商收入，冇付款字
    /// 眼判做收入，分類嗰陣 allowSupplierIncome
    /// 照跟性質。
    private static func beautyKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> BeautyKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "捐贈", "義賣", "慈善",
                               "donation", "donate",
                               "保險", "保費", "人壽",
                               "婚禮", "婚宴", "婚戒", "結婚",
                               "新娘", "姊妹裙", "禮金",
                               "人情", "帛金", "喪禮",
                               "殯儀", "遺體", "入殮",
                               "學校", "校服", "校鞋",
                               "學費", "課程", "補習", "書店",
                               "誠品", "文具", "教科書",
                               "培訓", "文憑", "證書課程",
                               "化妝班", "美容班", "美甲班",
                               "髮型班",
                               "外傭", "家傭", "工人姐姐",
                               "寵物", "貓糧", "狗糧", "獸醫",
                               "動物醫院", "剪毛",
                               // GH334：英文寵物美容唔俾裸
                               // salon 搶做人類美容（DOG
                               // GROOMING SALON 歸雜費，
                               // GROOMING SALON 照舊美容）。
                               "pet grooming", "dog grooming",
                               "cat grooming",
                               "機票", "航班", "酒店", "旅行團",
                               "健身月費", "健身中心", "瑜伽堂",
                               "普拉提堂", "私人教練", "康文署",
                               "醫院", "藥房", "牙醫",
                               "中醫", "物理治療", "藥物",
                               "疫苗", "體檢", "皮膚科",
                               "醫生", "手術", "針灸",
                               "刮痧", "拔罐", "奶粉", "尿片",
                               "嬰兒", "童裝", "陪月", "託嬰",
                               "兒童", "幼稚園",
                               "裝修", "泥水", "油漆工程",
                               "水電工程", "冷氣安裝", "訂造",
                               "搬屋", "迷你倉", "租金按金",
                               "按金退回", "入貨", "檔租",
                               "代購收入", "團購", "寄賣",
                               "二手賣出", "副業", "股票",
                               "基金", "投資", "股息",
                               // CI355：美容訂閱／貓糧訂閱按性質
                               // 分，唔俾裸「訂閱」排除走；串流／
                               // 軟件訂閱照舊唔入。
                               "強積金", "串流訂閱", "影視訂閱",
                               "音樂訂閱", "軟件訂閱", "netflix",
                               "spotify", "apple.com/bill",
                               "交稅", "稅款",
                               "貸款", "分期付款", "信用卡分期",
                               "律師", "訴訟", "簽證", "移民",
                               "護照", "院舍", "護老",
                               "管理費", "差餉", "按揭",
                               "供樓", "交租", "緊急基金",
                               "汽車", "車輛", "洗車", "車保",
                               "餐費", "外賣", "餐廳",
                               "茶餐廳", "酒樓", "咖啡",
                               "奶茶", "麵包", "蛋糕",
                               "超市", "街市", "菜檔", "買餸",
                               "百佳", "惠康", "一田",
                               "便利店", "7-eleven", "車費",
                               "月票", "港鐵", "巴士", "小巴",
                               "電車", "渡輪", "的士",
                               "停車場", "泊車", "隧道費",
                               "油站", "電費", "水費", "煤氣費",
                               "寬頻費", "電話費", "手機月費",
                               "上網費", "漫遊費", "中電",
                               "港燈", "水務署",
                               "精華片段", "精華遊",
                               "磨砂玻璃", "磨砂紙",
                               "洗頭水", "沐浴露", "牙膏",
                               "school shoes"]
                       + beautySalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "菜檔", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "誠品", "書店", "星巴克",
                               "麥當勞", "大家樂", "大快活",
                               "茶餐廳", "餐廳", "酒樓",
                               "咖啡", "藥房", "醫院", "診所",
                               "學校", "幼稚園", "健身中心",
                               "港鐵", "九巴", "城巴", "中電",
                               "港燈", "水務署", "香港寬頻",
                               "數碼通", "中國移動", "香港電訊",
                               "煤氣公司", "豐澤", "百老匯",
                               "屈臣氏", "萬寧", "莎莎",
                               "卓悅", "卡萊美", "淘寶",
                               "京東", "崇光"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, beautyBrandKeywords
                   + beautyExpenseKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "美容實付", "剪髮實付", "facial實付",
               "療程實付", "實付美容"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        // Round51 compile sweep 修 Round50：明講已
        // 付款／已扣賬賺回贈係買嘢支出，唔係收入；
        // 以前「Sephora買香水回贈積分已付款」俾明
        // 確收入詞表入面嘅「香水回贈」先判做收入，
        // Round50 嘅回贈守衛排喺後面救唔返。
        if lower.contains("回贈"),
           containsAny(lower, ["已付款", "付款成功",
                               "已扣賬", "已扣款",
                               "扣賬", "扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "退款", "退回",
                                "credited"]),
           containsInsuranceKeyword(
               lower, beautyBrandKeywords
                   + beautyExpenseKeywords
                   + beautyIncomeKeywords) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, beautyIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "refund"]),
           containsInsuranceKeyword(
               lower, beautyBrandKeywords
                   + beautyExpenseKeywords) {
            return .income
        }
        // Round50 compile sweep：回贈同退款退回一
        // 樣係收入——冇入表嘅複合詞（例如品牌名加
        // 回贈）唔好俾美容支出字眼判做支出；明講已
        // 付款／已扣賬嗰陣係買嘢賺回贈，照舊支出。
        if lower.contains("回贈"),
           !containsAny(lower, ["已付款", "付款成功",
                                "已扣賬", "已扣款",
                                "扣賬", "扣款"]),
           containsInsuranceKeyword(
               lower, beautyBrandKeywords
                   + beautyExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, beautyExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round49：分類按性質分——美容院髮廊租金人
    /// 工雜費，其餘美容院髮廊美甲 facial 脫毛醫
    /// 美化妝品一律美容。
    private static func beautyCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard beautyKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, beautyBusinessKeywords) {
            return .misc
        }
        return .beauty
    }

    /// Round50：香港醫療機構（養和仁安浸會聖保祿
    /// 聖德肋撒明德港怡中大醫院等私家醫院、威爾斯
    /// 瑪麗伊利沙伯屯門將軍澳廣華東區律敦治博愛仁
    /// 濟明愛東華等公立醫院、卓健醫思康健盈健尚至
    /// 仁健柏立基等診所集團、余仁生位元堂華潤堂龍
    /// 豐同仁堂等中藥保健鏈、希瑪眼科眼鏡 88 溥儀
    /// 眼鏡）。以前養和／仁安／聖保祿／卓健全名／
    /// 康健醫療全 repo 零命中，裸「養和醫院 HKD
    /// 8,800」靠「醫院」先入到醫療、「卓健 HKD
    /// 450」商戶抽唔到。萬寧屈臣氏莎莎裸名照舊跟
    /// Round47 慣例歸購物（萬寧買成人尿片既有規
    /// 格），明講藥房複合詞先按性質歸醫療；東華三
    /// 院保良局明愛裸名係慈善機構，唔入表，只認醫
    /// 院全名。英文品牌用字界判斷。
    private static let medicalBrandKeywords = [
        "養和醫院", "養和", "仁安醫院", "仁安",
        "香港浸信會醫院", "浸會醫院",
        "聖保祿醫院", "聖保祿",
        "聖德肋撒醫院", "聖德肋撒", "法國醫院",
        "明德國際醫院", "明德醫院",
        "港怡醫院", "港怡", "香港中文大學醫院",
        "中大醫院", "威爾斯親王醫院", "威爾斯",
        "瑪麗醫院", "伊利沙伯醫院", "屯門醫院",
        "將軍澳醫院", "廣華醫院", "廣華",
        "東區尤德夫人那打素醫院", "東區醫院",
        "律敦治醫院", "律敦治", "博愛醫院",
        "仁濟醫院", "明愛醫院", "東華醫院",
        "葛量洪醫院", "瑪嘉烈醫院",
        "基督教聯合醫院", "聯合醫院", "北區醫院",
        "大埔那打素醫院", "那打素醫院",
        "沙田醫院", "北大嶼山醫院", "天水圍醫院",
        "香港兒童醫院", "兒童醫院", "播道醫院",
        "嘉諾撒醫院", "寶血醫院", "荃灣港安醫院",
        "港安醫院", "靈實醫院", "雅麗氏何妙齡那打素醫院",
        "卓健醫療", "卓健", "醫思醫療", "醫思",
        "康健醫療", "盈健醫療", "盈健",
        "尚至醫療", "尚至", "仁健醫學", "仁健",
        "柏立基普通科門診", "柏立基",
        "聯合醫務", "時代醫療", "康橋醫療",
        "希愈醫療", "全仁醫務", "健滙專科",
        "香港專科", "毅力醫護", "盈柏醫學",
        "致康醫學", "農本方", "德善健",
        "北京同仁堂", "同仁堂", "余仁生",
        "位元堂", "華潤堂", "龍豐藥房", "龍豐",
        "維特健靈", "馬百良", "濟生堂",
        "希瑪眼科", "亮視點", "眼鏡88",
        "溥儀眼鏡", "雅柏牙科", "康齒牙科",
        "拜爾牙科", "仁愛牙科",
        "gleneagles", "hong kong sanatorium",
        "union hospital", "canossa hospital",
        "st paul's hospital", "st teresa's hospital",
        "matilda international", "hong kong adventist",
        "quality health care", "human health",
        "ump healthcare", "town health",
        "eu yan sang", "wai yuen tong",
        "vita green", "ha go"
    ]

    /// Round50：醫療開支泛稱（睇醫生診金藥費門診
    /// 覆診急症住院手術、牙醫補牙剝牙洗牙箍牙植牙
    /// 杜牙根智慧齒、中醫針灸推拿正骨脊醫拔罐刮痧
    /// 艾灸跌打、物理職業言語心理治療、專科眼科皮
    /// 膚科婦科兒科耳鼻喉骨科心臟科、驗身體檢驗血
    /// 抽血化驗 X 光磁力共振超聲波心電圖大腸鏡胃
    /// 鏡、疫苗流感針打針注射、配眼鏡隱形眼鏡激光
    /// 矯視助聽器輪椅、感冒藥退燒藥止痛藥抗生素眼
    /// 藥水藥膏活絡油、救護車醫療券），唔開新分
    /// 類，一律歸「醫療」。以前睇醫生／診金／藥費
    /// ／補牙／推拿／脊醫／驗身裸簡寫全 repo 零命
    /// 中（藥費淨 CSV 建議），裸「睇醫生 HKD
    /// 450」「診金 HKD 380」未知商戶＋其他＋轉賬
    /// 待確認。裸「眼鏡」唔入表——太陽眼鏡既有規
    /// 格歸其他；裸「按摩」唔入表——曼谷按摩既有
    /// 規格歸其他，穴位／足底按摩先係醫療；醫美微
    /// 整形美容、寵物醫療雜費、學童牙科教育、外傭
    /// 醫療家居、移民體檢雜費、醫療保險醫療但跟保
    /// 險輪次，喺 medicalKind 排除。
    private static let medicalExpenseKeywords = [
        "醫療開支", "醫療支出", "醫療費", "醫療",
        "醫務", "睇醫生", "看醫生", "診症", "診金",
        "門診費", "門診", "覆診", "急症室", "急症",
        "住院費", "住院", "手術費", "手術",
        "麻醉費", "麻醉科", "藥費", "藥物", "配藥",
        "處方藥", "西藥", "中藥", "診所", "醫院",
        "藥房", "藥行", "普通科", "專科醫生",
        "專科", "家庭醫生", "醫生", "牙醫", "牙科",
        "補牙", "剝牙", "洗牙", "箍牙", "植牙",
        "杜牙根", "根管治療", "智慧齒", "牙周病",
        "矯齒", "隱形牙套", "牙套", "假牙", "牙橋",
        "中醫", "針灸", "推拿", "正骨", "脊醫",
        "拔罐", "刮痧", "艾灸", "跌打", "骨傷",
        "穴位按摩", "足底按摩", "物理治療",
        "職業治療", "言語治療", "心理治療",
        "心理輔導", "心理諮詢", "臨床心理學家",
        "精神科", "眼科", "皮膚科", "婦科", "兒科",
        "耳鼻喉科", "耳鼻喉", "骨科", "心臟科",
        "腸胃科", "泌尿科", "腦神經科", "神經科",
        "腫瘤科", "血液科", "風濕科", "內分泌科",
        "呼吸科", "腎科", "肝臟科", "傳染病科",
        "放射科", "病理科", "老人科", "老年科",
        "婦產科", "驗身", "身體檢查", "健康檢查",
        "全身檢查", "體檢", "驗血", "抽血", "化驗",
        "驗尿", "驗大便", "x光", "磁力共振",
        "超聲波", "心電圖", "大腸鏡", "胃鏡",
        "乳房造影", "子宮頸抹片", "柏氏抹片",
        "前列腺檢查", "骨質密度", "驗骨",
        "聽力測試", "驗眼", "驗光", "配眼鏡",
        "老花眼鏡", "隱形眼鏡", "激光矯視",
        "lasik", "助聽器", "輪椅", "拐杖",
        "助行器", "助行架", "血壓計", "血糖機",
        "血糖試紙", "氧氣機", "呼吸機", "cpap",
        "睡眠窒息", "霧化器", "疫苗", "流感針",
        "新冠疫苗", "hpv疫苗", "肺炎疫苗",
        "帶狀疱疹疫苗", "打針", "注射",
        "感冒藥", "退燒藥", "止痛藥", "消炎藥",
        "抗生素", "胃藥", "止咳藥", "化痰藥",
        "鼻敏感藥", "眼藥水", "耳藥水", "藥膏",
        "藥油", "活絡油", "跌打酒", "維他命",
        "保健品", "魚油丸", "魚油", "葡萄糖胺",
        "益生菌", "葉黃素", "鈣片", "鐵丸", "葉酸",
        "營養師", "傷口護理", "換藥", "洗傷口",
        "拆線", "縫針", "打石膏", "夾板", "繃帶",
        "急救用品", "導尿管", "造口袋",
        "救護車費", "救護車", "醫療券",
        "長者醫療券", "衞生署", "衛生署", "醫管局",
        "復康", "護理中心", "護理員", "化療",
        "電療", "洗腎", "透析", "白內障", "青光眼",
        "黃斑", "血壓藥", "糖尿",
        "medical", "doctor", "clinic", "hospital",
        "pharmacy", "dental", "dentist",
        "physiotherapy", "physio", "chiropractor",
        "acupuncture", "vaccination", "vaccine",
        "health check", "blood test", "x-ray",
        "mri scan", "ct scan", "ultrasound",
        "endoscopy", "colonoscopy", "cataract",
        "optometrist", "contact lens",
        "hearing aid", "wheelchair", "ambulance",
        "prescription", "medicine",
        "consultation fee", "specialist",
        "psychiatrist", "psychologist",
        "counselling", "counseling", "healthcare"
    ]

    /// Round50：醫療場所營運開支係雜費，唔係自己
    /// 睇醫生——診所醫院藥房租金人工牌照跟營運開
    /// 支慣例歸雜費。入貨檔租照舊跟 Round32 副
    /// 業，唔入呢度。
    private static let medicalBusinessKeywords = [
        "診所租金", "醫院租金", "藥房租金",
        "牙科診所租金", "中醫診所租金",
        "診所人工", "醫院人工", "藥房人工",
        "診所牌照", "醫療牌照", "藥房牌照",
        "clinic rent", "pharmacy rent"
    ]

    /// Round50：醫療診金藥費住院手術牙科中醫體檢
    /// 疫苗退款、退回、回贈係收入，跟返開支分類
    /// （醫療），唔當薪金。以前「醫療退款 HKD
    /// 450」「診金退款 HKD 380」裸簡寫未知商戶，
    /// 醫療退款全 repo 零命中。醫療保險賠償跟保
    /// 險輪次，唔入呢度。
    private static let medicalIncomeKeywords = [
        "醫療退款", "醫療退回", "醫療回贈",
        "診金退款", "診金退回", "藥費退款",
        "藥費退回", "住院退款", "住院退回",
        "手術退款", "手術退回", "牙科退款",
        "牙醫退款", "中醫退款", "體檢退款",
        "驗身退款", "疫苗退款", "醫院退款",
        "診所退款", "藥房退款", "配眼鏡退款",
        "治療退款", "治療退回", "門診退款",
        "覆診退款", "急症退款", "睇醫生退款",
        // Round51 compile sweep 修 Round50：睇醫
        // 生診金藥費補牙牙醫中醫體檢疫苗回贈同機
        // 構品牌回贈退回以前冇入表，looksLikeIncome
        // 認唔到（回贈唔喺通用收入詞表）、商戶抽取
        // 抽剩裸名，跟 Round50 修美容回贈一樣。
        "睇醫生回贈", "睇醫生退回", "診金回贈",
        "藥費回贈", "住院回贈", "手術回贈",
        "牙科回贈", "牙科退回", "牙醫回贈",
        "牙醫退回", "補牙退款", "補牙回贈",
        "洗牙退款", "洗牙回贈", "中醫回贈",
        "中醫退回", "推拿退款", "推拿回贈",
        "脊醫退款", "體檢回贈", "體檢退回",
        "驗身回贈", "疫苗回贈", "疫苗退回",
        "流感針退款", "配眼鏡回贈", "配眼鏡退回",
        "隱形眼鏡退款", "醫院回贈", "醫院退回",
        "診所回贈", "診所退回", "藥房回贈",
        "藥房退回", "門診回贈", "門診退回",
        "覆診回贈", "覆診退回", "急症回贈",
        "治療回贈", "養和退款", "養和回贈",
        "養和退回", "仁安退款", "仁安回贈",
        "卓健退款", "卓健回贈", "卓健退回",
        "醫思退款", "醫思回贈", "余仁生退款",
        "余仁生回贈", "位元堂退款", "龍豐退款",
        "龍豐回贈", "眼鏡88退款",
        "補牙退回", "推拿退回", "針灸退款",
        "針灸回贈", "脊醫回贈", "物理治療退款",
        "物理治療回贈",
        "medical refund", "clinic refund",
        "dental refund", "pharmacy refund"
    ]

    /// Round50：醫療津貼同醫生護士牙醫中醫師物理
    /// 治療師藥劑師薪金工資收入、醫療補貼係收入，
    /// 歸「薪金」；medicalKind 排除，classify 另
    /// 外認返薪金。以前醫療津貼淨靠「津貼」通用
    /// 詞、醫生薪金／護士薪金全 repo 零命中，入賬
    /// 跌做醫療／其他。
    private static let medicalSalaryKeywords = [
        "醫療津貼", "醫療補貼", "醫生薪金",
        "護士薪金", "牙醫薪金", "中醫師薪金",
        "物理治療師薪金", "藥劑師薪金",
        "註冊護士薪金", "醫療人員薪金",
        "醫院工資", "診所工資", "醫生工資",
        "護士工資", "醫生收入", "護士收入",
        "牙醫收入", "中醫師收入", "醫院收入",
        "診所收入", "藥房收入", "醫生獎金",
        "護士獎金", "營養師薪金",
        "營養師收入", "治療師薪金",
        "護理員薪金", "視光師薪金",
        // Round51 compile sweep 修 Round50：機構
        // 品牌工資收入佣金獎金同醫護工資佣金以前
        // 冇入表，俾醫療字眼判做醫療支出（跟
        // Round50 修資生堂工資一樣）。人工係僱主
        // 營運開支，照舊雜費。
        "醫療工資", "醫療收入", "醫療薪金",
        "醫療佣金", "醫療獎金", "醫院薪金",
        "醫院佣金", "醫院獎金", "診所薪金",
        "診所佣金", "診所獎金", "藥房工資",
        "藥房薪金", "藥房佣金", "藥房獎金",
        "牙科工資", "牙科收入", "牙科薪金",
        "養和工資", "養和收入", "養和薪金",
        "養和佣金", "養和獎金", "仁安工資",
        "仁安收入", "聖保祿工資", "聖保祿收入",
        "港怡工資", "港怡收入", "卓健工資",
        "卓健收入", "卓健薪金", "卓健佣金",
        "卓健獎金", "醫思工資", "醫思收入",
        "盈健工資", "盈健收入", "尚至工資",
        "尚至收入", "余仁生工資", "余仁生收入",
        "位元堂工資", "位元堂收入",
        "華潤堂工資", "華潤堂收入", "龍豐工資",
        "龍豐收入", "眼鏡88工資", "眼鏡88收入",
        "醫生佣金", "護士佣金", "牙醫工資",
        "牙醫佣金", "牙醫獎金", "中醫師工資",
        "中醫師佣金", "中醫師獎金",
        "中醫工資", "中醫收入", "中醫佣金",
        "物理治療師工資", "物理治療師收入",
        "物理治療師佣金", "藥劑師工資",
        "藥劑師收入", "藥劑師佣金",
        "視光師工資", "視光師收入",
        "護理員工資", "護理員收入",
        "營養師工資", "營養師佣金",
        "治療師工資", "治療師收入",
        "註冊護士工資", "註冊護士收入",
        "醫療人員工資", "醫療人員收入",
        "medical allowance",
        "doctor salary", "nurse salary",
        "dentist salary"
    ]

    private static let medicalExpenseAllKeywords =
        medicalBrandKeywords + medicalExpenseKeywords
        + medicalBusinessKeywords

    private static let medicalCategoryKeywords =
        medicalExpenseAllKeywords + medicalIncomeKeywords

    /// Round50：醫療訊息方向種類。
    private enum MedicalKind {
        case expense, income
    }

    /// 判斷訊息係邊種醫療交易，唔係回 nil。病人
    /// 角度：醫院診所藥房睇醫生診金藥費牙醫中醫體
    /// 檢疫苗裸簡寫係俾出去嘅錢；退款回贈跟返開支
    /// 分類。餐飲買餸交通水電健身興趣美容育兒裝修
    /// 學校外傭寵物機票酒店保險捐款入貨副業投資訂
    /// 閱交稅貸款律師簽證院舍護老管理費差餉按揭、
    /// 醫療津貼醫生護士薪金（薪金）、醫療保險賠償
    /// （保險輪次）、學童牙科學生健康（教育）、外
    /// 傭醫療驗身（家居）、移民體檢醫療附加費（雜
    /// 費）、產檢分娩嬰兒疫苗（育兒）、醫美皮膚護
    /// 理（美容）、寵物動物醫院（雜費）、無國界醫
    /// 生捐款（雜費）、醫療課程（教育）、信用卡還
    /// 款全部唔入。商戶名優先：惠康買維他命、萬寧
    /// 買感冒藥照跟商戶表（跟萬寧買成人尿片既有規
    /// 格）；商戶名本身係醫療機構嗰陣唔俾零售排除
    /// 搶走。實付複合詞贏退款收入詞；退款複合詞贏
    /// 裸醫療支出詞。診所收到診金入賬係供應商收
    /// 入，冇付款字眼判做收入，分類嗰陣
    /// allowSupplierIncome 照跟性質。
    private static func medicalKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> MedicalKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "捐贈", "義賣", "慈善",
                               "無國界醫生", "紅十字會",
                               "doctors without borders",
                               "donation", "donate",
                               "保險", "保費", "人壽", "醫保",
                               "自願醫保", "工傷", "賠償",
                               "和解", "婚禮", "婚宴", "婚戒",
                               "結婚", "新娘", "禮金", "人情",
                               "帛金", "喪禮", "殯儀", "遺體",
                               "入殮", "學校", "校服", "校鞋",
                               "學費", "課程", "補習", "書店",
                               "誠品", "文具", "教科書",
                               "培訓", "文憑", "學童", "學生",
                               "外傭", "家傭", "工人姐姐",
                               "姐姐", "傭工", "菲傭", "印傭",
                               "寵物", "貓糧", "狗糧", "獸醫",
                               "動物醫院", "動物診所",
                               // GH334：動物醫療／牙科／物理
                               // 治療係獸醫雜費，唔俾裸醫療／
                               // 牙科／物理治療搶做人類醫療
                               // （城大動物醫療中心、動物牙科）。
                               "動物醫療", "動物牙科",
                               "動物物理治療",
                               // CI355：貓疫苗／狗疫苗係寵物雜費，
                               // 唔俾裸「疫苗」搶做人類醫療。
                               "貓疫苗", "狗疫苗", "寵物疫苗",
                               "毛孩疫苗",
                               "貓醫院", "狗醫院", "剪毛",
                               "機票", "航班", "酒店", "旅行團",
                               "健身", "瑜伽", "普拉提",
                               "健身月費", "健身中心", "瑜伽堂",
                               "普拉提堂", "私人教練", "康文署",
                               "運動治療", "運動復康",
                               "美容", "facial", "醫美",
                               "醫學美容", "微整形", "脫毛",
                               "剪髮", "美甲", "奶粉", "尿片",
                               "嬰兒", "童裝", "陪月", "託嬰",
                               "兒童疫苗", "兒童用品",
                               "兒童班", "兒童課程",
                               "兒童玩具", "幼稚園",
                               "產檢", "分娩",
                               "母嬰", "裝修", "泥水",
                               "油漆工程", "水電工程",
                               "冷氣安裝", "訂造", "搬屋",
                               "搬遷", "迷你倉", "租金按金",
                               "按金退回", "入貨", "檔租",
                               "代購收入", "團購", "寄賣",
                               "二手賣出", "副業", "股票",
                               "基金", "投資", "股息",
                               "強積金", "退休", "訂閱",
                               "netflix", "spotify",
                               "apple.com/bill", "交稅",
                               "稅款", "貸款", "分期付款",
                               "信用卡分期", "律師", "訴訟",
                               "簽證", "移民", "護照",
                               "醫療附加費", "院舍", "護老",
                               "安老", "老人院", "陪診",
                               "平安鐘", "管理費", "差餉",
                               "按揭", "供樓", "交租",
                               "緊急基金", "汽車", "車輛",
                               "洗車", "車保", "餐費", "外賣",
                               "餐廳", "茶餐廳", "酒樓",
                               "咖啡", "奶茶", "麵包", "蛋糕",
                               "超市", "街市", "菜檔", "買餸",
                               "百佳", "惠康", "一田",
                               "便利店", "7-eleven", "車費",
                               "月票", "港鐵", "巴士", "小巴",
                               "電車", "渡輪", "的士",
                               "停車場", "泊車", "隧道費",
                               "油站", "電費", "水費", "煤氣費",
                               "寬頻費", "電話費", "手機月費",
                               "上網費", "漫遊費", "中電",
                               "港燈", "水務署", "門票",
                               "演唱會", "戲院", "工作坊",
                               "興趣堂", "太陽眼鏡",
                               "veterinary", "animal hospital",
                               "animal clinic", "vet clinic",
                               "vet centre", "vet center",
                               "pet hospital", "pet clinic",
                               "beauty clinic",
                               "aesthetic clinic", "cosmetic",
                               "medical spa", "tuition",
                               "school", "course",
                               "school shoes"]
                       + medicalSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "菜檔", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "誠品", "書店", "星巴克",
                               "麥當勞", "大家樂", "大快活",
                               "茶餐廳", "餐廳", "酒樓",
                               "咖啡", "學校", "幼稚園",
                               "健身中心", "港鐵", "九巴",
                               "城巴", "中電", "港燈",
                               "水務署", "香港寬頻", "數碼通",
                               "中國移動", "香港電訊",
                               "煤氣公司", "豐澤", "百老匯",
                               "屈臣氏", "萬寧", "莎莎",
                               "卓悅", "卡萊美", "淘寶",
                               "京東", "崇光"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, medicalBrandKeywords
                   + medicalExpenseKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "醫療實付", "診金實付", "藥費實付",
               "住院實付", "實付醫療"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        // Round51 compile sweep 修 Round50：明講已
        // 付款／已扣賬賺回贈係買藥支出，唔係收入
        // （跟美容 Round51 修法一致）；以前「藥房
        // 買感冒藥回贈積分已付款」俾通用回贈
        // fallback 判做收入。
        if lower.contains("回贈"),
           containsAny(lower, ["已付款", "付款成功",
                               "已扣賬", "已扣款",
                               "扣賬", "扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "退款", "退回",
                                "credited"]),
           containsInsuranceKeyword(
               lower, medicalBrandKeywords
                   + medicalExpenseKeywords
                   + medicalIncomeKeywords) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, medicalIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "回贈", "refund"]),
           containsInsuranceKeyword(
               lower, medicalBrandKeywords
                   + medicalExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, medicalExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round50：分類按性質分——診所醫院藥房租金
    /// 人工雜費，其餘醫院診所藥房睇醫生診金藥費牙
    /// 醫中醫體檢疫苗一律醫療。
    private static func medicalCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard medicalKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, medicalBusinessKeywords) {
            return .misc
        }
        return .medical
    }

    /// Round51：香港寵物品牌／機構（Q-Pets、寵物
    /// 國度、寵物城、Whiskers N Paws、PetsOrder、
    /// 小佩 Petkit、愛護動物協會 SPCA、城大動物醫
    /// 療中心、Creature Comforts、Pets Central、
    /// Royal Canin、Orijen、Whiskas 偉嘉、Pedigree
    /// 糧食品牌）。Round18 已有商戶表，呢度補方向
    /// ／收入判斷共用表；以前毛孩／主子開支／絕
    /// 育／狗牌／漁護署／貓砂盆／魚糧／倉鼠全
    /// repo 零命中，裸「毛孩 HKD 680」「絕育 HKD
    /// 2,800」未知商戶＋其他＋轉賬待確認。英文品牌
    /// 用字界判斷，唔用裸 pet／vet（carpet／
    /// velvet 唔誤中）。
    private static let petBrandKeywords = [
        "q-pets", "寵物國度", "寵物城",
        "whiskers n paws", "whiskers & paws",
        "petsorder", "petkit", "小佩",
        "愛護動物協會", "spca",
        "城大動物醫療中心", "creature comforts",
        "pets central", "pet central",
        "the ark veterinary", "acorn veterinary",
        "royal canin", "orijen", "whiskas",
        "pedigree", "偉嘉", "漁護署"
    ]

    /// Round51：寵物開支泛稱（寵物開支毛孩貓主子
    /// 貓咪狗狗、獸醫動物醫院寵物疫苗絕育晶片狗
    /// 牌、寵物美容沖涼剪毛寄宿訓練保姆放狗、寵物
    /// 糧貓糧狗糧魚糧貓砂貓樹牽繩寵物推車、寵物驅
    /// 蟲跳蚤心絲蟲、寵物領養買貓買狗、寵物火化善
    /// 終），唔開新分類，一律歸「雜費」（跟
    /// Round18 慣例，唔污染人類醫療／美容）。寵物
    /// 咖啡店貓 cafe 寵物餐廳係人類餐飲、寵物保險
    /// 賠償跟保險輪次、寵物移民機票跟移民、寵物美
    /// 容課程教育、外傭照顧寵物家居，喺 petKind
    /// 排除。裸「晶片／項圈」唔入表——電子晶片／
    /// 時裝項圈唔係寵物；裸「蛋糕」唔入，寵物蛋糕
    /// 先入。
    private static let petExpenseKeywords = [
        "寵物開支", "寵物支出", "寵物費", "寵物",
        "毛孩開支", "毛孩", "貓主子", "主子開支",
        "主子糧", "主子用品", "貓咪開支", "貓咪",
        "狗狗開支", "狗狗", "貓貓開支",
        "獸醫診所", "獸醫", "動物醫院", "動物診所",
        "動物醫療", "動物牙科", "動物物理治療",
        "貓醫院", "狗醫院", "寵物醫療", "寵物診金",
        "寵物藥費", "寵物疫苗", "貓疫苗", "狗疫苗",
        "寵物體檢", "寵物手術", "寵物住院",
        "寵物急症", "寵物覆診", "寵物牙科",
        "寵物眼科", "寵物皮膚", "寵物絕育", "絕育",
        "寵物晶片", "狗晶片", "貓晶片", "植入晶片",
        "狗牌", "寵物牌照", "狗隻牌照",
        "寵物美容店", "寵物美容", "寵物沖涼",
        "寵物剪毛", "寵物造型", "寵物洗澡",
        "寵物清潔", "貓沖涼", "狗沖涼", "剪毛服務",
        "剪毛", "寵物寄宿", "寵物寄養", "寵物酒店",
        "寵物託管", "寵物托管", "寵物保姆",
        "放狗服務", "放狗", "遛狗", "寵物訓練",
        "狗隻訓練", "犬隻訓練", "寵物的士",
        "寵物接送", "寵物托運", "寵物店", "寵物街",
        "寵物糧", "寵物食品", "寵物用品", "寵物零食",
        "寵物玩具", "寵物百貨", "寵物電器",
        "寵物推車", "寵物背包", "寵物包", "貓包",
        "寵物攝影", "寵物蛋糕", "寵物用品展",
        "寵物展", "貓糧訂購", "貓糧", "狗糧訂購",
        "狗糧", "魚糧", "鳥糧", "兔糧", "龜糧",
        "倉鼠糧", "倉鼠", "貓砂盆", "貓砂",
        "豆腐貓砂", "豆腐砂", "貓樹", "貓爬架",
        "貓抓板", "逗貓棒", "貓罐頭", "狗罐頭",
        "主食罐", "貓乾糧", "濕糧", "貓條",
        "貓零食", "狗零食", "狗尿墊", "貓玩具",
        "狗玩具", "貓奶粉", "狗奶粉", "寵物奶粉",
        "牽繩", "狗帶", "寵物項圈", "狗項圈",
        "貓項圈", "智能貓砂機", "自動餵食器",
        "寵物飲水機", "水族用品", "水族", "魚缸",
        "寵物驅蟲", "貓驅蟲", "狗驅蟲", "驅蟲",
        "跳蚤", "心絲蟲", "杜蟲", "除蚤", "防蚤",
        "寵物保健", "寵物維他命", "寵物益生菌",
        "寵物領養", "動物領養", "領養費",
        "買貓", "買狗", "寵物購買", "寵物火化",
        "寵物善終", "寵物骨灰", "寵物墓地",
        "pet shop", "petshop", "pet food",
        "pet grooming", "dog grooming",
        "cat grooming", "pet boarding",
        "dog boarding", "pet hotel", "pet sitting",
        "pet sitter", "doggy daycare",
        "dog training", "pet taxi", "pet supplies",
        "pet expense", "pet expenses",
        "veterinary", "animal hospital",
        "animal clinic", "vet clinic",
        "vet centre", "vet center"
    ]

    /// Round51：寵物場所營運開支係雜費，唔係自己
    /// 養寵物——寵物店獸醫診所租金人工牌照跟營運
    /// 開支慣例歸雜費。入貨檔租照舊跟 Round32 副
    /// 業，唔入呢度。
    private static let petBusinessKeywords = [
        "寵物店租金", "獸醫診所租金",
        "寵物美容店租金", "寵物酒店租金",
        "寵物店人工", "獸醫診所人工",
        "寵物美容店人工", "寵物店牌照",
        "pet shop rent"
    ]

    /// Round51：寵物貓糧獸醫寵物美容寄宿退款、退
    /// 回、回贈係收入，跟返開支分類（雜費），唔當
    /// 薪金。以前「寵物退款 HKD 200」「貓糧回贈
    /// HKD 30」裸簡寫未知商戶，寵物退款全 repo 零
    /// 命中。寵物保險賠償退款跟保險輪次，唔入呢
    /// 度。
    private static let petIncomeKeywords = [
        "寵物退款", "寵物退回", "寵物回贈",
        "貓糧退款", "貓糧退回", "貓糧回贈",
        "狗糧退款", "狗糧回贈", "獸醫退款",
        "獸醫退回", "獸醫回贈", "動物醫院退款",
        "寵物美容退款", "寵物美容回贈",
        "寵物寄宿退款", "寵物酒店退款",
        "寵物店退款", "寵物店回贈", "寵物用品退款",
        "貓砂退款", "小佩退款", "小佩回贈",
        "q-pets退款", "q-pets回贈",
        "寵物糧退款", "毛孩退款",
        // Round52 sweep：毛孩／絕育／狗牌／貓砂／
        // 寄宿回贈退回以前 looksLikeIncome 認唔到。
        "毛孩回贈", "毛孩退回", "絕育退款",
        "絕育回贈", "狗牌退款", "貓砂回贈",
        "貓砂退回", "寵物寄宿回贈",
        "寵物酒店回贈", "小佩退回",
        "q-pets退回", "寵物用品回贈",
        // Round52 sweep 補：狗糧寵物美容寄宿店糧
        // 國度回贈退回同寵物醫療疫苗退款以前
        // looksLikeIncome 認唔到。
        "狗糧退回", "寵物美容退回",
        "寵物寄宿退回", "寵物店退回",
        "寵物用品退回", "寵物糧回贈",
        "寵物糧退回", "寵物國度退款",
        "寵物國度回贈", "寵物國度退回",
        "愛護動物協會退款", "spca退款",
        "寵物疫苗退款", "寵物醫療退款",
        "寵物醫療回贈",
        "pet refund", "vet refund",
        "pet food refund"
    ]

    /// Round51：寵物津貼同獸醫寵物美容師寵物店薪
    /// 金工資收入佣金獎金、寵物補貼係收入，歸「薪
    /// 金」；petKind 排除，classify 另外認返薪
    /// 金。以前寵物津貼／獸醫薪金全 repo 零命中，
    /// 入賬跌做雜費／其他。寵物托管收入／放狗收入
    /// Round32 已入副業表，唔喺呢度重複加，靠
    /// petKind 排除表放行俾副業預檢（GH347）。
    private static let petSalaryKeywords = [
        "寵物津貼", "寵物補貼", "獸醫薪金",
        "獸醫工資", "獸醫收入", "獸醫佣金",
        "獸醫獎金", "寵物美容師薪金",
        "寵物美容師工資", "寵物美容師收入",
        "寵物美容師佣金", "寵物店薪金",
        "寵物店工資", "寵物店收入", "寵物店佣金",
        "寵物店獎金", "寵物保姆收入",
        "寵物保姆工資", "放狗工資",
        "寵物托管工資", "寵物託管工資",
        "小佩工資", "小佩收入", "petkit工資",
        "q-pets工資", "q-pets收入",
        // Round52 sweep：品牌機構工資收入佣金獎金
        // 以前俾寵物字眼判做雜費支出（跟 Round51
        // 醫療 sweep 一致）。
        "寵物國度工資", "寵物國度收入",
        "寵物國度佣金", "寵物國度獎金",
        "whiskers n paws工資",
        "愛護動物協會工資", "愛護動物協會收入",
        "spca工資", "spca收入",
        "城大動物醫療中心工資",
        "royal canin工資", "漁護署工資",
        "漁護署收入", "寵物保姆佣金",
        "寵物保姆獎金", "放狗佣金",
        // Round52 sweep 補：小佩 Q-Pets 薪金佣金
        // 獎金、寵物訓練師保姆薪金以前俾寵物字眼
        // 判做雜費支出。
        "寵物工資", "寵物收入", "寵物薪金",
        "寵物佣金", "寵物獎金", "小佩薪金",
        "小佩佣金", "小佩獎金", "petkit收入",
        "petkit薪金", "petkit佣金",
        "q-pets薪金", "q-pets佣金",
        "q-pets獎金", "寵物國度薪金",
        "寵物城工資", "寵物城收入",
        "愛護動物協會薪金", "漁護署薪金",
        "寵物美容師獎金", "寵物保姆薪金",
        "寵物訓練師工資", "寵物訓練師收入",
        "寵物訓練師薪金",
        "pet allowance", "vet salary",
        "veterinarian salary"
    ]

    private static let petExpenseAllKeywords =
        petBrandKeywords + petExpenseKeywords
        + petBusinessKeywords

    private static let petCategoryKeywords =
        petExpenseAllKeywords + petIncomeKeywords

    /// Round51：寵物訊息方向種類。
    private enum PetKind {
        case expense, income
    }

    /// 判斷訊息係邊種寵物交易，唔係回 nil。主人
    /// 角度：寵物店獸醫貓糧毛孩裸簡寫係俾出去嘅
    /// 錢；退款回贈跟返開支分類。餐飲咖啡店買餸交
    /// 通水電健身學校外傭保險捐款機票移民訂閱入貨
    /// 副業投資交稅貸款管理費差餉按揭、寵物津貼獸
    /// 醫薪金（薪金）、寵物保險賠償（保險輪次）、
    /// 寵物美容課程（教育）、信用卡還款全部唔入。
    /// 商戶名優先：惠康買貓糧、HKTVmall 買貓砂照
    /// 跟商戶表；商戶名本身係寵物品牌嗰陣唔俾零售
    /// 排除搶走。實付複合詞贏退款收入詞；退款複合
    /// 詞贏裸寵物支出詞。寵物店收到貓糧入賬係供應
    /// 商收入，冇付款字眼判做收入，分類嗰陣
    /// allowSupplierIncome 照跟性質。
    private static func petKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> PetKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "捐贈", "義賣", "慈善",
                               "donation", "donate",
                               "保險", "保費", "人壽", "賠償",
                               "婚禮", "婚宴", "婚戒", "結婚",
                               "新娘", "禮金", "人情", "帛金",
                               "喪禮", "殯儀", "遺體", "入殮",
                               "學校", "校服", "校鞋", "學費",
                               "課程", "補習", "書店", "誠品",
                               "文具", "教科書", "培訓",
                               "外傭", "家傭", "工人姐姐",
                               "機票", "航班", "旅行團",
                               "簽證", "移民", "護照",
                               "健身", "瑜伽", "普拉提",
                               "私人教練", "康文署",
                               "嬰兒", "童裝", "陪月", "託嬰",
                               "幼稚園", "裝修", "泥水",
                               "油漆工程", "水電工程",
                               "冷氣安裝", "訂造", "搬屋",
                               "搬遷", "迷你倉", "租金按金",
                               "按金退回", "入貨", "檔租",
                               "代購收入", "團購", "寄賣",
                               // GH347：寵物托管／放狗收入係
                               // Round32 副業薪金，唔俾寵物
                               // 托管／放狗支出字眼搶做雜費
                               // （寵物預檢行先過副業預檢）。
                               "寵物托管收入", "寵物託管收入",
                               "放狗收入",
                               "二手賣出", "副業", "股票",
                               "基金", "投資", "股息",
                               // CI355：美容訂閱／貓糧訂閱按性質
                               // 分，唔俾裸「訂閱」排除走；串流／
                               // 軟件訂閱照舊唔入。
                               "強積金", "串流訂閱", "影視訂閱",
                               "音樂訂閱", "軟件訂閱", "netflix",
                               "spotify", "apple.com/bill",
                               "交稅", "稅款", "貸款",
                               "分期付款", "信用卡分期",
                               "律師", "訴訟", "管理費",
                               "差餉", "按揭", "供樓", "交租",
                               "緊急基金", "汽車", "車輛",
                               "洗車", "車保", "餐費", "外賣",
                               "餐廳", "茶餐廳", "酒樓",
                               "咖啡", "cafe", "奶茶",
                               "麵包", "超市", "街市", "菜檔",
                               "買餸", "百佳", "惠康", "一田",
                               "便利店", "7-eleven", "車費",
                               "月票", "港鐵", "巴士", "小巴",
                               "電車", "渡輪", "停車場",
                               "泊車", "隧道費", "油站",
                               "電費", "水費", "煤氣費",
                               "寬頻費", "電話費", "手機月費",
                               "上網費", "漫遊費", "中電",
                               "港燈", "水務署", "門票",
                               "演唱會", "戲院", "工作坊",
                               "興趣堂", "太陽眼鏡",
                               "school shoes"]
                       + petSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "菜檔", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "誠品", "書店", "星巴克",
                               "麥當勞", "大家樂", "大快活",
                               "茶餐廳", "餐廳", "酒樓",
                               "咖啡", "學校", "幼稚園",
                               "健身中心", "港鐵", "九巴",
                               "城巴", "中電", "港燈",
                               "水務署", "香港寬頻", "數碼通",
                               "中國移動", "香港電訊",
                               "煤氣公司", "豐澤", "百老匯",
                               "屈臣氏", "萬寧", "莎莎",
                               "卓悅", "卡萊美", "淘寶",
                               "京東", "崇光", "hktvmall"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, petBrandKeywords
                   + petExpenseKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "寵物實付", "貓糧實付", "獸醫實付",
               "實付寵物"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        // Round52 sweep：明講已付款／已扣賬賺回贈
        // 係買貓糧支出，唔係收入（跟醫療 Round51
        // 修法一致）；以前「買貓糧回贈積分已付款」
        // 俾通用回贈 fallback 判做收入。
        if lower.contains("回贈"),
           containsAny(lower, ["已付款", "付款成功",
                               "已扣賬", "已扣款",
                               "扣賬", "扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "退款", "退回",
                                "credited"]),
           containsInsuranceKeyword(
               lower, petBrandKeywords
                   + petExpenseKeywords
                   + petIncomeKeywords) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, petIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "回贈", "refund"]),
           containsInsuranceKeyword(
               lower, petBrandKeywords
                   + petExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, petExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round51：分類按性質分——寵物毛孩貓糧獸醫
    /// 寵物美容寄宿同寵物店租金人工一律雜費。
    private static func petCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard petKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        return .misc
    }

    /// Round52：香港日常社交開支用詞，全部歸「社
    /// 交」（唔開新分類，同利是／人情／飲宴既有慣
    /// 例一致）：社交開支泛稱、利是紅包人情費喜
    /// 酒、聚會聚餐飯局派對慶生歡送迎新慶功散水
    /// 團年開年春茗公司晚宴、送禮生日聖誕情人節
    /// 母親節父親節禮物賀年禮盒送月餅探病慰問
    /// 金、夾錢 AA 制請客做東、同學會社團工會會
    /// 費。以前聚會／派對／送禮／生日禮物／夾錢
    /// ／團年飯／收利是全 repo 零命中，裸「利是
    /// HKD 500」「聚餐 HKD 680」未知商戶＋轉賬待
    /// 確認。唔用裸「禮物／蛋糕／花」：一般購物／
    /// 餐飲／花束購物既有規格，只認明確複合詞；
    /// 英文 party 只認複合詞，唔搶 party 泛稱。
    private static let socialExpenseKeywords = [
        "社交開支", "社交支出", "社交費",
        "社交活動", "社交",
        "派利是", "利是錢", "利是", "派紅包",
        "紅包", "人情費", "飲喜酒", "喜酒",
        "賀禮",
        "朋友聚會", "同事聚餐", "同學聚會",
        "家庭聚會", "聚會費", "聚會",
        "聚餐費", "聚餐", "朋友飯局",
        "同事飯局", "飯局", "生日派對",
        "聖誕派對", "新年派對", "派對費",
        "派對", "生日會", "慶祝生日", "慶生",
        "歡送會", "迎新會", "慶功宴",
        "慶功酒", "散水宴", "團年飯",
        "開年飯", "團年宴", "開年宴", "春茗",
        "公司晚宴", "週年晚宴", "周年晚宴",
        "送禮費", "送禮", "生日禮物",
        "聖誕禮物", "交換禮物", "情人節禮物",
        "母親節禮物", "父親節禮物",
        "拜年賀禮", "賀年禮盒", "送月餅",
        "月餅禮盒", "探病慰問", "慰問金",
        // Round61：節日送禮社交——節日禮物禮盒／
        // 中秋端午新年禮盒／賀年禮品／拜年禮物／
        // 送糭／聖誕送禮／利是封／生日飯冬至飯中
        // 秋飯做冬以前零命中跌其他／餐飲。裸月餅
        // 糭自己食餐飲、年貨超市，唔入呢度。
        "節日禮物", "節日禮盒", "節日送禮",
        "節日開支", "節日支出", "中秋禮盒",
        "中秋送禮", "端午禮盒", "端午送禮",
        "新年禮盒", "賀年禮品", "賀年送禮",
        "拜年禮物", "送糭", "送粽", "糭禮盒",
        "粽禮盒", "聖誕送禮", "利是封",
        "利是支出", "派利是錢", "生日飯",
        "冬至飯", "中秋飯", "做冬",
        "festival gift", "holiday gift",
        "christmas present",
        "慰問禮物", "送花",
        "夾錢食飯", "夾錢", "aa制", "夾份",
        "請客", "請食飯", "做東",
        "同學會費", "同學會", "社團會費",
        "工會會費", "宗親會費", "鄉親會費",
        "social expense", "social expenses",
        "lai see", "laisee", "red packet",
        "reunion dinner", "birthday party",
        "christmas party", "party fee",
        "birthday gift", "christmas gift",
        "split bill", "gathering fee"
    ]

    /// Round52：派對／聚會場地營運開支係雜費，唔
    /// 係自己社交——場地租金人工跟營運開支慣例歸
    /// 雜費。
    private static let socialBusinessKeywords = [
        "派對場地租金", "聚會場地租金",
        "派對公司租金", "派對公司人工",
        "聚會場地人工", "party venue rent"
    ]

    /// Round52：收利是／收紅包／收到賀禮同聚會派
    /// 對送禮退款退回係收入，跟返開支分類「社
    /// 交」，唔當薪金。裸「利是／紅包」唔入呢度
    /// ——派利是嗰陣係支出，方向由收／入賬字眼決
    /// 定（見 socialKind）。以前「收利是 HKD
    /// 500」全 repo 零命中，入賬跌做其他／轉賬。
    private static let socialIncomeKeywords = [
        "收到利是", "收利是", "利是收入",
        "逗利是", "收到紅包", "收紅包",
        "紅包收入", "收到賀禮", "賀禮收入",
        "收到生日禮物", "聚會退款",
        "聚餐退款", "派對退款", "派對退回",
        "聚會退回", "聚餐退回", "送禮退款",
        "利是退回", "紅包退回", "團年飯退款",
        "夾錢退回", "慰問金收入",
        // Round53 sweep 修 Round52：利是聚會派對送
        // 禮回贈／生日禮物退款退回／夾錢退款以前
        // looksLikeIncome 認唔到（回贈唔喺收入表）、
        // 裸簡寫抽唔到成個商戶。
        "利是回贈", "紅包回贈", "賀禮回贈",
        "賀禮退回", "聚會回贈", "聚餐回贈",
        "派對回贈", "送禮回贈", "送禮退回",
        "生日禮物退款", "生日禮物退回",
        "生日禮物回贈", "聖誕禮物退款",
        "團年飯回贈", "團年飯退回",
        "夾錢退款", "夾錢回贈", "喜酒退款",
        "同學會費退款",
        "節日禮物退款", "聖誕禮物退回",
        "交換禮物退款", "生日飯退款",
        "中秋禮盒退款", "賀年禮盒退款",
        "利是錢收入",
        "lai see received", "red packet received",
        "party refund", "gathering refund"
    ]

    /// Round52：社交津貼補貼、開工利是（僱主俾）、
    /// 活動統籌／派對公司薪金工資收入佣金係收
    /// 入，歸「薪金」；socialKind 排除，classify
    /// 另外認返薪金。以前社交津貼／開工利是全
    /// repo 零命中。
    private static let socialSalaryKeywords = [
        "社交津貼", "社交補貼", "開工利是",
        // Round61：僱主俾嘅利是係薪金收入，唔係派
        // 利是社交支出——花紅利是以前俾「利是」判
        // 社交支出（方向都反埋）；收工／公司／老闆
        // ／僱主利是、開工紅包同開工利是同一規格。
        // 派利是俾親友／收利是照舊社交。
        "花紅利是", "利是花紅", "收工利是",
        "公司利是", "老闆利是", "僱主利是",
        "開工紅包", "花紅紅包",
        "活動統籌薪金", "活動統籌工資",
        "活動統籌收入", "活動統籌佣金",
        "派對公司薪金", "派對公司工資",
        "派對公司收入", "派對公司佣金",
        // Round53 sweep 修 Round52：社交工資佣金獎
        // 金／派對公司獎金／派對聚會統籌／司儀工資
        // 收入以前俾社交字眼判做社交支出、
        // looksLikeIncome 認唔到。
        "活動統籌獎金", "派對公司獎金",
        "派對統籌薪金", "派對統籌工資",
        "派對統籌收入", "派對統籌佣金",
        "派對統籌獎金", "聚會統籌工資",
        "聚會統籌收入", "聚會統籌佣金",
        "活動司儀工資", "活動司儀收入",
        "活動司儀佣金", "司儀工資",
        "司儀收入", "司儀佣金",
        "社交工資", "社交佣金", "社交獎金",
        "social allowance"
    ]

    private static let socialExpenseAllKeywords =
        socialExpenseKeywords + socialBusinessKeywords

    private static let socialCategoryKeywords =
        socialExpenseAllKeywords + socialIncomeKeywords

    /// Round52：社交訊息方向種類。開支同收利是／
    /// 退款歸社交，場地營運歸雜費，津貼開工利是
    /// 歸薪金（唔入呢度）。
    private enum SocialKind {
        case expense, income
    }

    /// 判斷訊息係邊種社交交易，唔係回 nil。主人
    /// 角度：利是聚會派對送禮夾錢裸簡寫係俾出去
    /// 嘅錢；收利是收紅包退款跟返社交。婚禮禮金
    /// 帛金喪禮滿月百日宴謝師宴歡送宴退休（既有
    /// 社交輪次）、外傭利是（家居）、校友會費
    /// （教育）、超市禮券（超市）、花束鮮花手信
    /// （購物）、生日蛋糕（餐飲）、慈善晚宴捐款
    /// （雜費）、寵物派對（雜費）、KTV 戲院演唱
    /// 會（娛樂）、社交媒體訂閱、保險學校外傭機
    /// 票移民健身美容醫療、社交津貼開工利是（薪
    /// 金）、信用卡還款全部唔入。商戶名優先：惠
    /// 康買賀年禮盒、崇光買生日禮物、麥當勞生日
    /// 派對照跟商戶表；酒樓團年飯唔喺零售名單，
    /// 照歸社交。實付複合詞贏退款收入詞；退款複
    /// 合詞贏裸社交支出詞。場地收到聚會費入賬係
    /// 供應商收入，冇付款字眼判做收入，分類嗰陣
    /// allowSupplierIncome 照跟性質。
    private static func socialKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> SocialKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "捐贈", "義賣", "慈善",
                               "donation", "donate",
                               "保險", "保費", "人壽", "賠償",
                               "婚禮", "婚宴", "婚紗", "結婚",
                               "新娘", "禮金", "帛金",
                               "喪禮", "殯儀", "遺體", "入殮",
                               "滿月", "百日宴", "謝師宴",
                               "歡送宴", "退休", "校友會",
                               "學校", "校服", "校鞋", "學費",
                               "課程", "補習", "書店", "誠品",
                               "文具", "教科書", "培訓",
                               "外傭", "家傭", "姐姐利是",
                               "工人姐姐", "寵物", "貓糧",
                               "狗糧", "機票", "航班",
                               "旅行團", "簽證", "移民",
                               "護照", "健身", "瑜伽",
                               "普拉提", "私人教練", "康文署",
                               "嬰兒", "童裝", "陪月", "託嬰",
                               "幼稚園", "裝修", "泥水",
                               "油漆工程", "水電工程",
                               "冷氣安裝", "訂造", "搬屋",
                               "搬遷", "迷你倉", "租金按金",
                               "按金退回", "入貨", "檔租",
                               "代購收入", "團購", "寄賣",
                               "二手賣出", "副業", "股票",
                               "基金", "投資", "股息",
                               "強積金", "訂閱", "netflix",
                               "spotify", "apple.com/bill",
                               "社交媒體", "社交平台",
                               "交稅", "稅款", "貸款",
                               "分期付款", "信用卡分期",
                               "律師", "訴訟", "管理費",
                               "差餉", "按揭", "供樓", "交租",
                               "緊急基金", "汽車", "車輛",
                               "洗車", "車保", "超市禮券",
                               "花束", "鮮花", "花店", "手信",
                               "伴手禮", "生日蛋糕", "蛋糕店",
                               "ktv", "卡拉ok", "戲院",
                               "演唱會", "門票", "工作坊",
                               "興趣堂", "太陽眼鏡",
                               "醫院", "診所", "藥房",
                               "美容院", "剪髮", "facial",
                               "買樓", "首期",
                               "school shoes"]
                       + socialSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "菜檔", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "誠品", "書店", "星巴克",
                               "麥當勞", "大家樂", "大快活",
                               "茶餐廳", "咖啡", "學校",
                               "幼稚園", "健身中心", "港鐵",
                               "九巴", "城巴", "中電", "港燈",
                               "水務署", "香港寬頻", "數碼通",
                               "中國移動", "香港電訊",
                               "煤氣公司", "豐澤", "百老匯",
                               "屈臣氏", "萬寧", "莎莎",
                               "卓悅", "卡萊美", "淘寶",
                               "京東", "崇光", "hktvmall"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, socialExpenseKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "社交實付", "利是實付", "聚會實付",
               "實付社交"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        // Round52：明講已付款賺回贈係俾錢支出，唔
        // 係收入（跟寵物 sweep 修法一致）。
        if lower.contains("回贈"),
           containsAny(lower, ["已付款", "付款成功",
                               "已扣賬", "已扣款",
                               "扣賬", "扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "退款", "退回",
                                "credited"]),
           containsInsuranceKeyword(
               lower, socialExpenseKeywords
                   + socialIncomeKeywords) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, socialIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "回贈", "refund"]),
           containsInsuranceKeyword(
               lower, socialExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, socialExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round52：分類按性質分——利是聚會派對送禮
    /// 夾錢一律社交，派對聚會場地租金人工雜費。
    private static func socialCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard socialKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, socialBusinessKeywords) {
            return .misc
        }
        return .social
    }

    /// Round53：香港日常教育開支用詞（成人／持續
    /// 進修／專業嗰套，唔重複 Round37 學校同
    /// Round20 學生嗰套），全部歸「教育」（唔開新
    /// 分類，跟學費補習課程既有慣例）：教育進修培
    /// 訓課程學習泛稱、網課網上遙距錄播直播一對一
    /// 小組課程同學習平台、語言課程語言班、專業證
    /// 書文憑學位碩士博士大學課程、成人職業技能在
    /// 職培訓、講座研討會讀書會、教材書籍參考書練
    /// 習冊題庫學習用品圖書證、考牌專業資格會計師
    /// 地產保險證券導遊救生員急救安全考試、升學留
    /// 學顧問海外升學暑期交流、導師費私人導師、培
    /// 訓教育學習中心補習中心進修學院同大專院校簡
    /// 稱。以前網課／培訓費／進修費／教材／研討會
    /// ／語言班／日文班／考牌費／升學顧問／Udemy
    /// ／Coursera 全 repo 零命中，裸「網課 HKD
    /// 680」「培訓費 HKD 3,000」未知商戶＋其他＋
    /// 轉賬待確認，課程費轉賬成功變自己戶口轉賬。
    /// 唔用裸「課程／培訓／教育／書／班」做 Kind
    /// 關鍵字——工作坊興趣堂娛樂、外傭培訓家居、
    /// 美容醫療寵物課程各跟性質、買書購物、航班交
    /// 通都唔係呢度，只認明確複合詞同機構平台名；
    /// 裸課程教育大學照舊靠商戶表分類。
    private static let educationExpenseKeywords = [
        "教育開支", "教育支出", "教育費用", "教育費",
        "進修開支", "進修費", "培訓開支", "培訓費",
        "課程開支", "課程費用", "課程費",
        "學習開支", "學習費", "讀書開支", "讀書費",
        "課程登記", "課程報名", "培訓報名",
        "講座報名",
        "網課", "網上課程", "線上課程", "遙距課程",
        "錄播課程", "直播課程", "一對一課程",
        "小組課程", "團體課程", "私人課程",
        "學習平台", "udemy", "coursera",
        "skillshare", "masterclass", "duolingo",
        "udemy課程", "coursera課程",
        "duolingo月費", "skillshare月費",
        "masterclass課程",
        "語言課程", "語言班", "語言中心", "語言學校",
        "英文課程", "英文班", "英語課程",
        "日文課程", "日文班", "日語課程",
        "韓文課程", "韓文班", "韓語課程",
        "普通話課程", "廣東話課程", "廣東話班",
        "法文課程", "法文班", "法語課程",
        "德文課程", "德文班",
        "西班牙文課程", "西班牙文班", "意大利文班",
        "專業課程", "專業考試", "證書課程",
        "文憑課程", "學位課程", "碩士課程",
        "博士課程", "大學課程", "成人教育",
        "職業培訓", "技能培訓", "在職培訓",
        "職前培訓", "入職培訓", "管理課程",
        "領導課程", "銷售課程", "市場推廣課程",
        "數碼營銷課程", "編程課程", "程式設計課程",
        "python課程", "excel課程", "會計課程",
        "財務課程", "設計課程", "室內設計課程",
        "碩士學費", "博士學費", "兼讀制課程",
        "全日制課程", "遙距學習", "網上學習",
        "混合學習", "持續進修課程", "進修課程",
        "培訓課程", "教育課程", "興趣班", "謝師宴",
        "講座費", "講座", "研討會費", "研討會",
        "學術研討會", "讀書會費",
        "教材費", "教材", "書籍費", "買書費",
        "參考書", "練習冊", "題庫", "模擬試卷",
        "學習用品", "圖書證", "借書證",
        "圖書館會員費", "電子教材",
        "考牌費", "專業資格考試", "會計師考試",
        "hkicpa", "hkicpa考試", "acca",
        "acca考試", "cfa考試",
        "地產代理考試", "保險中介人考試",
        "證券考試", "期貨考試", "導遊考試",
        "領隊考試", "救生員考試", "急救證書",
        "急救課程", "安全主任課程", "地盤安全課程",
        "綠卡課程", "建造業安全課程", "公開考試",
        "入學試費", "專業資格", "資歷架構課程",
        "升學顧問費", "升學顧問", "留學顧問費",
        "留學顧問", "留學申請費", "海外升學",
        "暑期交流", "交流課程", "遊學課程",
        "導師費", "私人導師", "一對一導師",
        "培訓機構", "培訓中心", "教育機構",
        "教育中心", "學習中心", "補習中心",
        "補習社", "補習費", "進修學院",
        "專業進修學校", "hku space",
        "職業訓練局", "vtc", "vtc課程",
        "僱員再培訓",
        "再培訓課程", "erb課程",
        "港大", "中大", "科大", "理大", "城大",
        "浸大", "嶺大", "教大", "都會大學",
        "樹仁大學", "恒生大學", "珠海學院",
        "明愛專上學院", "學費",
        "education expense", "education expenses",
        "online course", "language course",
        "training course", "training fee",
        "course fee", "seminar fee", "textbook",
        "study materials", "exam fee",
        "professional exam", "language school",
        "training centre", "training center",
        "education centre", "education center",
        "learning centre", "learning center",
        "cram school", "tuition fee"
    ]

    /// Round53：培訓／教育／補習／語言中心營運開
    /// 支同企業員工培訓係雜費，唔係自己進修——場
    /// 地租金人工跟營運開支慣例歸雜費。
    private static let educationBusinessKeywords = [
        "培訓中心租金", "培訓中心人工",
        "教育中心租金", "教育中心人工",
        "補習中心租金", "補習中心人工",
        "語言中心租金", "語言中心人工",
        "培訓機構租金", "培訓機構人工",
        "教育機構租金", "培訓場地租金",
        "企業培訓費", "員工培訓費",
        "企業培訓", "員工培訓",
        "education centre rent",
        "training centre rent"
    ]

    /// Round53：課程／培訓／教育／進修／網課／教
    /// 材／講座退款退回回贈係收入，跟返開支分類
    /// 「教育」，唔當薪金。裸「課程／培訓」唔入呢
    /// 度——俾課程費嗰陣係支出，方向由退款／入賬
    /// 字眼決定（見 educationKind）。以前「課程退
    /// 款 HKD 680」全 repo 零命中，入賬跌做其他
    /// ／轉賬。
    private static let educationIncomeKeywords = [
        "課程退款", "課程退回", "課程回贈",
        "培訓退款", "培訓退回", "培訓回贈",
        "教育退款", "教育退回", "教育回贈",
        "進修退款", "進修退回", "網課退款",
        "網課退回", "教材退款", "教材退回",
        "講座退款", "講座退回", "研討會退款",
        "語言課程退款", "專業考試退款",
        "考牌費退款", "升學顧問退款",
        "留學申請退款", "導師費退款",
        "學習平台退款", "udemy退款",
        "coursera退款", "duolingo退款",
        "學費退款", "學費退回",
        // Round54 sweep 修 Round53：網課／教材／講
        // 座／進修回贈複合詞以前唔喺收入表，
        // looksLikeIncome 認唔到、裸標題俾支出詞
        // 判做已知消費商戶。
        "網課回贈", "教材回贈", "講座回贈",
        "研討會回贈", "進修回贈", "語言課程回贈",
        "專業考試回贈", "考牌費回贈", "導師費回贈",
        "學習平台回贈", "udemy回贈", "學費回贈",
        "education refund", "course refund",
        "training refund", "online course refund",
        "seminar refund", "textbook refund"
    ]

    /// Round53：培訓進修教育津貼補貼資助、培訓導
    /// 師講師教師收入工資薪金、培訓教育機構工資收
    /// 入、課程講座研討會收入係收入，歸「薪金」；
    /// educationKind 排除，classify 另外認返薪
    /// 金。以前培訓津貼／進修津貼／教育津貼全
    /// repo 零命中。
    private static let educationSalaryKeywords = [
        "培訓津貼", "培訓補貼", "進修津貼",
        "進修補貼", "教育津貼", "教育補貼",
        "培訓資助", "教育資助", "再培訓津貼",
        "學習津貼", "培訓導師收入",
        "培訓導師工資", "講師收入", "講師工資",
        "講師薪金", "教師收入", "培訓機構工資",
        "培訓機構收入", "教育機構工資",
        "教育機構收入", "補習中心工資",
        "課程收入", "講座收入", "研討會收入",
        // Round54 sweep 修 Round53：教育／培訓／講
        // 師教師工資佣金獎金、培訓教育機構佣金獎
        // 金以前俾教育字眼判做教育支出。
        "教育工資", "教育佣金", "教育獎金",
        "培訓工資", "培訓佣金", "培訓獎金",
        "進修獎金", "講師佣金", "講師獎金",
        "教師工資", "教師佣金", "教師獎金",
        "培訓導師佣金", "培訓導師獎金",
        "培訓機構佣金", "培訓機構獎金",
        "教育機構佣金", "教育機構獎金",
        "補習中心收入", "補習中心佣金",
        "補習中心獎金", "課程佣金", "課程獎金",
        "講座佣金", "講座獎金",
        "研討會佣金", "研討會獎金",
        "education allowance", "training allowance",
        "training subsidy", "lecturer income",
        "teacher income"
    ]

    private static let educationExpenseAllKeywords =
        educationExpenseKeywords + educationBusinessKeywords

    private static let educationCategoryKeywords =
        educationExpenseAllKeywords + educationIncomeKeywords

    /// Round53：教育訊息方向種類。開支同課程退款
    /// 歸教育，中心營運企業培訓歸雜費，津貼講師收
    /// 入歸薪金（唔入呢度）。
    private enum EducationKind {
        case expense, income
    }

    /// 判斷訊息係邊種教育交易，唔係回 nil。企喺學
    /// 員角度：教育開支網課培訓進修教材裸簡寫係俾
    /// 出去嘅錢；課程退款跟返教育。學校飯堂（餐
    /// 飲）、補習收入（副業薪金）、學生八達通（交
    /// 通）、學生簽證學歷認證移民（雜費）、學生貸
    /// 款（債務教育）、教育基金儲蓄持續進修基金
    /// （自己戶口搬移／學校津貼）、工作坊興趣堂
    /// （娛樂）、外傭培訓（家居）、託嬰陪月（育
    /// 兒）、寵物訓練（雜費）、婚禮喪禮滿月（社
    /// 交）、社交媒體訂閱、保險賠償保費、醫院診
    /// 所、機票旅行、基金強積金、捐款慈善、教育
    /// 津貼講師收入（薪金）、信用卡還款全部唔入。
    /// 商戶名優先：惠康買教材、崇光買學習用品照跟
    /// 商戶表；誠品買參考書唔喺零售名單，照歸教
    /// 育。實付複合詞贏退款收入詞；退款複合詞贏裸
    /// 教育支出詞。培訓中心收到課程費入賬係供應商
    /// 收入，冇付款字眼判做收入，分類嗰陣
    /// allowSupplierIncome 照跟性質。
    private static func educationKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> EducationKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "慈善",
                               "donation", "donate",
                               "教育基金", "教育儲蓄",
                               "學費儲蓄", "讀書基金",
                               "持續進修基金",
                               "學生貸款", "學貸",
                               "教育貸款", "進修貸款",
                               "student loan",
                               "學生八達通", "student octopus",
                               "學生簽證", "學歷認證",
                               "移民", "簽證",
                               "學校飯堂", "學校食堂", "小食部",
                               "school canteen",
                               "補習收入", "教琴收入",
                               "工作坊", "興趣堂",
                               "外傭", "家傭", "工人姐姐",
                               "託嬰", "托兒", "陪月", "嬰兒",
                               "寵物", "貓糧", "狗糧",
                               "獸醫", "動物",
                               "婚禮", "婚宴", "結婚",
                               "喪禮", "殯儀", "帛金",
                               "滿月", "百日宴",
                               "社交媒體", "社交平台", "訂閱",
                               "保險賠償", "理賠", "保費",
                               "人壽保險", "醫療保險",
                               "家居保險", "旅遊保險", "車保",
                               "醫院", "診所", "藥房",
                               "睇醫生", "診金",
                               "機票", "航班", "旅行團", "酒店",
                               "基金", "強積金", "股息",
                               "交稅", "稅款", "律師", "訴訟",
                               "管理費", "差餉", "按揭",
                               "供樓", "交租", "租金按金",
                               "搬屋", "迷你倉", "裝修", "泥水",
                               "退休", "年金", "緊急基金",
                               "院舍", "護老", "入貨", "檔租",
                               "副業", "二手賣出", "代購收入",
                               "健身月費", "健身年費",
                               "瑜伽堂", "瑜伽月費",
                               "普拉提堂", "教練費",
                               "美容院", "剪髮", "facial",
                               "超市禮券", "花束", "生日蛋糕",
                               "ktv", "戲院", "演唱會",
                               "中獎", "派彩", "管理大廈",
                               "管理大樓", "宗教", "大會堂",
                               "中大西洋"]
                       + educationSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "星巴克", "麥當勞", "大家樂",
                               "茶餐廳", "咖啡", "港鐵",
                               "九巴", "中電", "港燈",
                               "水務署", "香港寬頻", "數碼通",
                               "煤氣公司", "豐澤", "百老匯",
                               "屈臣氏", "萬寧", "莎莎",
                               "淘寶", "京東", "崇光",
                               "hktvmall"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, educationExpenseKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "教育實付", "課程實付", "培訓實付",
               "實付教育"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        // Round53：明講已付款賺回贈係俾錢支出，唔
        // 係收入（跟社交修法一致）。
        if lower.contains("回贈"),
           containsAny(lower, ["已付款", "付款成功",
                               "已扣賬", "已扣款",
                               "扣賬", "扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "退款", "退回",
                                "credited"]),
           containsInsuranceKeyword(
               lower, educationExpenseKeywords
                   + educationIncomeKeywords) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, educationIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "回贈", "refund"]),
           containsInsuranceKeyword(
               lower, educationExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, educationExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round53：分類按性質分——教育開支網課培訓
    /// 進修教材一律教育，培訓教育中心租金人工企業
    /// 員工培訓雜費。
    private static func educationCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard educationKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, educationBusinessKeywords) {
            return .misc
        }
        return .education
    }

    /// Round54：香港日常旅行交通用詞（機票航班航
    /// 空公司、高鐵船票、機場接送租車），全部歸
    /// 「交通」（唔開新分類，跟車費機場快綫既有慣
    /// 例）：機票來回單程、機場稅燃油附加費行李
    /// 選座、國泰港快大灣區長榮華航全日空日航韓
    /// 亞大韓新航酷航亞航樂桃捷星等航空公司、高
    /// 鐵票船票港澳船、機場巴士接送、自駕租車。
    /// 以前旅行開支／酒店費／Trip.com／Agoda／
    /// Airbnb／郵輪／旅行社全 repo 零命中，裸
    /// 「機票 HKD 3,800」「酒店費 HKD 2,400」未
    /// 知商戶＋其他＋轉賬待確認，東京酒店簽賬分
    /// 類跌做其他。唔用裸「旅行／旅遊／飛」做
    /// Kind 關鍵字——學校旅行教育、蜜月旅行社
    /// 交、旅遊保險家居、旅遊簽證雜費、外傭機票
    /// 家居都唔係呢度，只認明確複合詞同品牌名。
    private static let travelTransportKeywords = [
        "機票費", "機票預訂", "來回機票", "單程機票",
        "機票", "航班費", "機場稅", "燃油附加費",
        "行李費", "託運行李", "額外行李", "選座費",
        "航空公司", "國泰航空", "國泰",
        "cathay pacific", "cathay",
        "香港快運", "hk express", "hkexpress",
        "大灣區航空", "greater bay airlines",
        "長榮航空", "中華航空", "全日空",
        "日本航空", "韓亞航空", "大韓航空",
        "新加坡航空", "酷航", "亞洲航空",
        "airasia", "air asia", "樂桃航空",
        "peach aviation", "捷星", "jetstar",
        "宿霧太平洋", "cebu pacific",
        "泰國航空", "越南航空", "馬來西亞航空",
        "中國國際航空", "中國東方航空",
        "中國南方航空", "海南航空", "吉祥航空",
        "春秋航空", "airline", "airlines",
        "flight ticket", "air ticket", "airfare",
        "高鐵票", "高鐵車票", "港澳船票", "船票",
        "噴射飛航", "turbojet", "金光飛航",
        "cotai water jet", "機場巴士", "機場接送",
        "租車費", "自駕租車", "rental car",
        "car rental"
    ]

    /// Round54：香港日常旅行住宿玩樂用詞（旅行旅
    /// 遊旅費泛稱、旅行團自由行機加酒、酒店民宿
    /// 住宿訂房同訂房平台、旅行社、導遊領隊、景
    /// 點門票郵輪），全部歸「娛樂」（唔開新分
    /// 類，跟 Klook／主題公園既有慣例；機票嗰邊
    /// 歸交通，見 travelTransportKeywords）。
    private static let travelLeisureKeywords = [
        "旅行開支", "旅行支出", "旅行費用", "旅行費",
        "旅遊開支", "旅遊支出", "旅遊費用", "旅遊費",
        "旅費", "去旅行", "旅行登記",
        "旅行團報名", "旅行團費", "旅行團",
        "旅遊報名", "自由行套票", "自由行",
        "機加酒", "旅遊套票", "旅行套票",
        "度假開支", "度假費",
        "酒店費", "酒店住宿", "酒店訂房",
        "酒店預訂", "酒店", "住宿費", "住宿",
        "訂房費", "訂房", "民宿費", "民宿",
        "青年旅舍", "度假村", "resort",
        "airbnb", "agoda", "booking.com",
        "expedia", "trip.com", "hotels.com",
        "traveloka", "klook", "kkday",
        "旅行社", "永安旅遊", "康泰旅行社",
        "美麗華旅遊", "縱橫遊", "東瀛遊",
        "新華旅遊", "中國旅行社", "中旅社",
        "導遊費", "領隊費", "景點門票",
        "旅遊景點", "景點費", "郵輪費", "郵輪",
        "主題樂園門票", "樂園門票",
        "travel expense", "travel expenses",
        "tour fee", "hotel fee", "hotel booking",
        "accommodation", "sightseeing", "cruise",
        "travel agency", "tour guide fee"
    ]

    /// Round54：旅行社／旅遊公司／酒店／航空公司
    /// 營運開支同企業出差係雜費，唔係自己去玩——
    /// 場地租金人工跟營運開支慣例歸雜費，出差差
    /// 旅係公司開支唔係個人娛樂。
    private static let travelBusinessKeywords = [
        "旅行社租金", "旅行社人工",
        "旅遊公司租金", "旅遊公司人工",
        "酒店租金", "酒店人工",
        "航空公司租金", "航空公司人工",
        "企業旅遊費", "公司旅遊費", "員工旅遊費",
        "出差開支", "出差費", "差旅費", "差旅開支",
        "商務旅行費",
        "travel agency rent", "hotel rent"
    ]

    /// Round54：機票航班高鐵船票租車退款退回回贈
    /// 同延誤行李賠償係收入，跟返開支分類「交
    /// 通」，唔當薪金。以前「機票退款」靠外傭輪
    /// 次先認到，裸機票退款分類跌做其他／轉賬。
    private static let travelTransportIncomeKeywords = [
        "機票退款", "機票退回", "機票回贈",
        "航班退款", "航班取消退款",
        "航空公司退款", "國泰退款",
        "香港快運退款", "行李費退款",
        "選座費退款", "高鐵票退款", "船票退款",
        "租車退款", "航班延誤賠償", "延誤賠償",
        "行李賠償",
        "flight refund", "airfare refund",
        "airline refund",
        // Round55 sweep 修 Round54：航班／高鐵票／
        // 船票／租車／行李費回贈退回以前冇入表，裸
        // 簡寫俾機票交通支出詞判做支出。
        "航班回贈", "航班退回", "航空公司回贈",
        "國泰回贈", "國泰退回", "香港快運回贈",
        "行李費回贈", "行李費退回", "選座費回贈",
        "高鐵票回贈", "高鐵票退回", "高鐵回贈",
        "船票回贈", "船票退回", "租車回贈",
        "租車退回", "機場接送退款", "機場接送回贈"
    ]

    /// Round54：旅行旅遊旅行團酒店住宿訂房民宿郵
    /// 輪景點退款退回回贈係收入，跟返開支分類
    /// 「娛樂」，唔當薪金。裸「旅行／酒店」唔入
    /// 呢度——俾酒店費嗰陣係支出，方向由退款／
    /// 入賬字眼決定（見 travelKind）。
    private static let travelLeisureIncomeKeywords = [
        "旅行退款", "旅行退回", "旅行回贈",
        "旅遊退款", "旅遊退回", "旅遊回贈",
        "旅行團退款", "旅行團退回", "旅行團回贈",
        "酒店退款", "酒店退回", "酒店回贈",
        "住宿退款", "住宿退回",
        "訂房退款", "訂房退回", "民宿退款",
        "郵輪退款", "景點門票退款", "導遊費退款",
        "自由行退款",
        "klook退款", "kkday退款", "agoda退款",
        "expedia退款", "airbnb退款",
        "trip.com退款",
        "hotel refund", "tour refund",
        "travel refund", "accommodation refund",
        // Round55 sweep 修 Round54：旅行團／住宿／
        // 訂房／民宿／郵輪／景點／導遊費／自由行回
        // 贈退回以前冇入表，裸簡寫俾酒店旅行支出詞
        // 判做支出。
        "住宿回贈", "訂房回贈", "民宿回贈",
        "民宿退回", "郵輪回贈", "郵輪退回",
        "景點門票回贈", "景點回贈", "景點退款",
        "導遊費回贈", "導遊費退回", "自由行回贈",
        "自由行退回",
        "klook回贈", "kkday回贈", "agoda回贈",
        "expedia回贈", "airbnb回贈", "trip.com回贈",
        "klook退回", "agoda退回", "airbnb退回",
        // Round55 sweep 補：領隊費／機加酒／訂房
        // 平台回贈退回以前冇入表。
        "領隊費退款", "領隊費回贈",
        "機加酒退款", "機加酒回贈",
        "kkday退回", "expedia退回",
        "trip.com退回", "booking.com退款",
        "booking.com回贈", "traveloka退款",
        "traveloka回贈", "景點門票退回"
    ]

    private static let travelIncomeKeywords =
        travelTransportIncomeKeywords
        + travelLeisureIncomeKeywords

    /// Round54：旅遊旅行出差差旅津貼補貼、導遊領
    /// 隊旅行社航空公司機師空服酒店工資收入佣金
    /// 獎金係收入，歸「薪金」；travelKind 排除，
    /// classify 另外認返薪金。以前旅遊津貼／出
    /// 差津貼全 repo 零命中。酒店收入唔入呢度
    /// ——嗰個係供應商收入，跟返娛樂性質。
    private static let travelSalaryKeywords = [
        "旅遊津貼", "旅行津貼", "出差津貼",
        "差旅津貼", "旅費津貼",
        "旅遊補貼", "旅行補貼", "出差補貼",
        "導遊收入", "導遊工資", "導遊佣金",
        "導遊獎金", "領隊收入", "領隊工資",
        "領隊佣金", "旅行社工資", "旅行社收入",
        "旅行社佣金", "旅遊公司工資",
        "航空公司工資", "航空公司收入",
        "機師收入", "機師工資",
        "空中服務員工資", "空中服務員收入",
        "酒店工資", "酒店獎金",
        "travel allowance", "tour guide income",
        "flight attendant salary", "pilot salary",
        // Round55 sweep 修 Round54：旅行／旅遊／機
        // 票／酒店／旅行團工資佣金獎金以前俾旅行字
        // 眼判做旅行支出，唔係薪金收入。
        "旅行工資", "旅行佣金", "旅行獎金",
        "旅遊工資", "旅遊佣金", "旅遊獎金",
        "機票佣金", "機票獎金", "酒店佣金",
        "旅行團佣金", "旅行團獎金",
        "領隊獎金", "旅行社獎金",
        "旅遊公司佣金", "旅遊公司獎金",
        "航空公司佣金", "航空公司獎金",
        "機師佣金", "機師獎金",
        "空中服務員佣金", "空中服務員獎金",
        "空服工資", "空服收入", "酒店收入佣金",
        // Round55 sweep 補：國泰／訂房平台／旅行
        // 社旅遊公司收入薪金以前俾品牌字眼判做旅
        // 行支出（Klook／KKday 同步入
        // entertainmentSalaryKeywords；酒店收入
        // 照舊供應商收入，唔入呢度）。
        "旅行收入", "旅遊收入",
        "旅行薪金", "旅遊薪金",
        "酒店薪金", "國泰工資",
        "國泰佣金", "國泰獎金",
        "國泰薪金", "國泰收入",
        "國泰航空工資", "國泰航空佣金",
        "香港快運工資", "香港快運佣金",
        "旅行社薪金", "旅遊公司收入",
        "旅遊公司薪金", "永安旅遊工資",
        "永安旅遊佣金", "永安旅遊收入",
        "新華旅遊工資", "中旅社工資",
        "中旅社收入", "導遊薪金",
        "領隊薪金", "機師薪金",
        "空中服務員薪金", "出差獎金",
        "差旅獎金", "郵輪工資",
        "郵輪佣金", "郵輪獎金",
        "民宿工資", "度假村工資",
        "klook工資", "klook佣金",
        "klook獎金", "klook收入",
        "kkday工資", "kkday佣金",
        "kkday獎金", "kkday收入",
        "agoda工資", "agoda佣金",
        "agoda收入", "expedia工資",
        "expedia收入", "airbnb工資",
        "airbnb收入", "trip.com工資",
        "trip.com收入", "booking.com工資",
        "booking.com收入"
    ]

    private static let travelExpenseKeywords =
        travelTransportKeywords + travelLeisureKeywords

    private static let travelExpenseAllKeywords =
        travelExpenseKeywords + travelBusinessKeywords

    private static let travelCategoryKeywords =
        travelExpenseAllKeywords + travelIncomeKeywords

    /// Round54：旅行訊息方向種類。機票歸交通、酒
    /// 店旅行團歸娛樂、營運出差歸雜費，津貼導遊
    /// 收入歸薪金（唔入呢度）。
    private enum TravelKind {
        case expense, income
    }

    /// 判斷訊息係邊種旅行交易，唔係回 nil。企喺
    /// 旅客角度：旅行開支機票酒店旅行團裸簡寫係
    /// 俾出去嘅錢；機票酒店退款跟返性質。旅遊保
    /// 險（保險家居）、簽證護照移民（雜費）、外
    /// 傭機票住宿（家居）、學校旅行遊學交流團
    /// （教育）、蜜月婚宴謝師宴（社交）、寵物酒
    /// 店（雜費）、酒店租車按金預授權（凍結額
    /// 度）、兌換外幣積分兌換（轉賬）、漫遊電話
    /// 卡（水電家居）、酒店自助餐下午茶宴會（餐
    /// 飲社交）、手信行李箱旅行用品（購物）、聚
    /// 餐聚會派對（社交）、訂閱、捐款慈善、課程
    /// 培訓補習學生（教育）、醫院診所（醫療）、
    /// 基金強積金、旅遊出差津貼導遊收入（薪
    /// 金）、信用卡還款全部唔入。商戶名優先：惠
    /// 康買旅行用品、崇光買行李箱照跟商戶表。實
    /// 付複合詞贏退款收入詞；退款複合詞贏裸旅行
    /// 支出詞。酒店旅行社收到訂房旅行團費入賬係
    /// 供應商收入，冇付款字眼判做收入，分類嗰陣
    /// allowSupplierIncome 照跟性質。
    private static func travelKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> TravelKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "慈善",
                               "donation", "donate",
                               "旅遊保險", "保險賠償", "理賠",
                               "保費", "簽證", "護照",
                               "移民", "學歷認證",
                               "外傭", "家傭", "工人姐姐",
                               "姐姐機票",
                               "學校旅行", "學校", "遊學",
                               "交流團", "考察團",
                               "蜜月", "婚宴", "婚禮",
                               "謝師宴", "寵物", "動物",
                               "酒店按金", "租車按金",
                               "按金授權", "預授權",
                               "預先授權", "授權凍結",
                               "訂閱", "漫遊", "兌換",
                               "八達通增值", "增值",
                               "社交媒體", "社交平台",
                               "工作坊", "興趣堂",
                               "託嬰", "托兒", "陪月", "嬰兒",
                               "喪禮", "殯儀", "帛金",
                               "滿月", "百日宴",
                               "基金", "強積金", "股息",
                               "交稅", "稅款", "律師", "訴訟",
                               "管理費", "差餉", "按揭",
                               "供樓", "交租", "租金按金",
                               "搬屋", "迷你倉", "裝修",
                               "退休", "年金", "緊急基金",
                               "院舍", "護老", "入貨", "檔租",
                               "副業", "二手賣出", "代購收入",
                               "健身月費", "健身年費",
                               "瑜伽", "美容院", "剪髮",
                               "facial", "超市禮券", "花束",
                               "生日蛋糕", "ktv", "戲院",
                               "演唱會", "中獎", "派彩",
                               "國泰君安", "自助餐", "下午茶",
                               "酒店餐廳", "酒店酒樓", "宴會",
                               "手信", "行李箱", "旅行用品",
                               "旅行喼", "旅遊sim", "sim卡",
                               "電話卡", "補習",
                               "課程", "培訓", "醫院",
                               "診所", "藥房", "睇醫生",
                               "診金", "聚餐", "聚會",
                               "派對", "團年飯"]
                       + travelSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "星巴克", "麥當勞", "大家樂",
                               "茶餐廳", "咖啡", "港鐵",
                               "九巴", "中電", "港燈",
                               "水務署", "香港寬頻", "數碼通",
                               "煤氣公司", "豐澤", "百老匯",
                               "屈臣氏", "萬寧", "莎莎",
                               "淘寶", "京東", "崇光",
                               "hktvmall"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, travelExpenseKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "旅行實付", "機票實付", "酒店實付",
               "實付旅行"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        // Round54：明講已付款賺回贈係俾錢支出，唔
        // 係收入（跟教育修法一致）。
        if lower.contains("回贈"),
           containsAny(lower, ["已付款", "付款成功",
                               "已扣賬", "已扣款",
                               "扣賬", "扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "退款", "退回",
                                "credited"]),
           containsInsuranceKeyword(
               lower, travelExpenseKeywords
                   + travelIncomeKeywords) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, travelIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "回贈", "refund"]),
           containsInsuranceKeyword(
               lower, travelExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, travelExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round54：分類按性質分——旅行社酒店航空公
    /// 司租金人工企業出差雜費、機加酒旅行團自由
    /// 行套票娛樂、機票航班高鐵船票交通、旅行開
    /// 支酒店民宿景點郵輪娛樂。退款跟返性質：機
    /// 票退款交通、酒店退款娛樂。
    private static func travelCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard travelKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, travelBusinessKeywords) {
            return .misc
        }
        if containsInsuranceKeyword(lower, [
               "機加酒", "旅行團", "自由行",
               "旅遊套票", "旅行套票"]) {
            return .entertainment
        }
        if containsInsuranceKeyword(
            lower, travelTransportKeywords
                + travelTransportIncomeKeywords) {
            return .transport
        }
        return .entertainment
    }

    /// Round55：香港日常訂閱開支用詞（訂閱費／自
    /// 動續訂／會員月費年費泛稱、串流影視音樂、
    /// 雲端軟件 AI、遊戲會員、報紙雜誌電子書、
    /// 創作者會員），唔開新分類，一律歸「訂閱」
    /// （跟 Netflix／Spotify／iCloud 既有慣例）。
    /// 以前訂閱費／訂閱開支／自動續訂／Apple
    /// Music／Google One／PS Plus／Game Pass／
    /// 報紙訂閱全 repo 零命中，裸「訂閱費 HKD
    /// 88」「自動續訂 HKD 98」未知商戶＋其他＋
    /// 轉賬待確認。唔用裸「月費／年費／會員費」
    /// 做關鍵字——健身月費娛樂、寬頻月費家居、超
    /// 市會員費超市、龕位年費社交、律師會年費其
    /// 他各跟原本慣例，只認訂閱複合詞同品牌名。
    /// 英文品牌用字界判斷，max／viu／apple 裸名
    /// 唔入表太易誤中。
    private static let subscriptionExpenseKeywords = [
        "訂閱開支", "訂閱支出", "訂閱費用", "訂閱費",
        "訂閱服務費", "訂閱服務", "訂閱計劃",
        "訂閱方案", "訂閱月費", "訂閱年費",
        "月費訂閱", "年費訂閱", "會員訂閱",
        "會員月費", "會員年費", "自動續訂",
        "續訂費", "續訂費用", "訂閱續期",
        "訂閱登記", "訂閱申請", "會員登記費",
        "月費計劃", "訂閱制",
        "影視訂閱", "串流訂閱", "音樂訂閱",
        "電視訂閱", "電視月費", "有線電視",
        "寬頻電視", "軟件訂閱", "軟體訂閱",
        "軟件月費", "雲端訂閱", "雲端儲存",
        "雲端空間", "網盤會員", "遊戲訂閱",
        "遊戲會員", "報紙訂閱", "雜誌訂閱",
        "電子報訂閱", "新聞訂閱", "電子書訂閱",
        "有聲書訂閱", "學習平台訂閱", "網課訂閱",
        "課程訂閱", "社交媒體訂閱", "社交平台訂閱",
        "ai訂閱", "應用訂閱", "app訂閱",
        "頻道會員", "健身app訂閱", "訂閱",
        "netflix", "disney+", "disneyplus",
        "hbo max", "now tv", "nowtv",
        "mytvsuper", "viu premium", "apple tv+",
        "appletv+", "prime video", "amazon prime",
        "youtube premium", "youtube music",
        "愛奇藝", "騰訊視頻", "優酷", "芒果tv",
        "哔哩哔哩會員", "bilibili會員", "hoy tv",
        "spotify", "apple music", "kkbox",
        "joox", "tidal", "deezer", "amazon music",
        "音樂串流", "串流月費", "影視月費",
        "netflix月費",
        "icloud+", "icloud", "google one",
        "dropbox", "onedrive", "microsoft 365",
        "microsoft365", "office 365", "adobe",
        "creative cloud", "canva", "figma",
        "notion", "chatgpt", "openai",
        "claude pro", "claude訂閱",
        "google ai pro", "gemini advanced",
        "perplexity", "github copilot",
        "copilot訂閱", "nordvpn", "expressvpn",
        "surfshark", "vpn訂閱", "1password",
        "lastpass", "bitwarden", "evernote",
        "todoist", "百度網盤", "apple.com/bill",
        "playstation plus", "ps plus", "psn會員",
        "xbox game pass", "game pass",
        "nintendo switch online", "switch online",
        "ea play", "ubisoft+",
        "明報訂閱", "經濟日報訂閱", "信報訂閱",
        "南華早報訂閱", "scmp訂閱",
        "kindle unlimited", "audible", "kobo plus",
        "patreon", "twitch訂閱", "onlyfans",
        "headspace", "strava",
        "subscription fee", "subscription expense",
        "subscription plan", "monthly subscription",
        "annual subscription", "auto-renew",
        "auto renew", "streaming subscription"
    ]

    /// Round55：訂閱平台／串流公司營運開支係雜
    /// 費，唔係自己訂閱——場地租金人工跟營運開支
    /// 慣例歸雜費。
    private static let subscriptionBusinessKeywords = [
        "訂閱平台租金", "訂閱平台人工",
        "串流平台租金", "串流平台人工",
        "軟件公司租金", "軟件公司人工",
        "訂閱服務租金", "訂閱服務人工",
        "streaming platform rent"
    ]

    /// Round55：訂閱／串流／品牌退款退回回贈同取
    /// 消訂閱退款係收入，跟返開支分類「訂閱」，
    /// 唔當薪金。裸「月費退款／年費退款」唔入呢
    /// 度——健身月費／龕位年費退款各跟原本分類，
    /// 方向由退款字眼決定（見 subscriptionKind）。
    private static let subscriptionIncomeKeywords = [
        "訂閱退款", "訂閱退回", "訂閱回贈",
        "訂閱費退款", "訂閱費退回", "訂閱費回贈",
        "自動續訂退款", "續訂退款", "續訂退回",
        "取消訂閱退款", "會員月費退款",
        "會員年費退款", "串流訂閱退款",
        "串流訂閱退回", "串流回贈", "影視訂閱退款",
        "音樂訂閱退款", "軟件訂閱退款",
        "雲端訂閱退款", "遊戲訂閱退款",
        "報紙訂閱退款", "雜誌訂閱退款",
        "netflix退款", "netflix退回", "netflix回贈",
        "spotify退款", "spotify退回", "spotify回贈",
        "disney+退款", "icloud退款", "icloud退回",
        "youtube premium退款", "now tv退款",
        "mytvsuper退款", "apple music退款",
        "google one退款", "microsoft 365退款",
        "chatgpt退款", "canva退款", "notion退款",
        "adobe退款", "dropbox退款", "patreon退款",
        "subscription refund", "auto-renew refund"
    ]

    /// Round55：訂閱津貼補貼、平台品牌工資收入佣
    /// 金獎金、頻道訂閱收入係收入，歸「薪金」；
    /// subscriptionKind 排除，classify 另外認返
    /// 薪金。以前訂閱津貼／Netflix 工資全 repo
    /// 零命中。平台收到訂閱費入賬唔入呢度——嗰個
    /// 係供應商收入，跟返訂閱性質。
    private static let subscriptionSalaryKeywords = [
        "訂閱津貼", "訂閱補貼", "串流津貼",
        "訂閱收入", "頻道訂閱收入",
        "訂閱工資", "訂閱佣金", "訂閱獎金",
        "netflix工資", "netflix收入", "netflix佣金",
        "netflix獎金", "spotify工資", "spotify收入",
        "串流平台工資", "串流平台收入",
        "串流平台佣金", "軟件公司工資",
        "軟件公司收入", "軟件公司佣金",
        "平台工資",
        "subscription allowance",
        "streaming allowance"
    ]

    private static let subscriptionExpenseAllKeywords =
        subscriptionExpenseKeywords
        + subscriptionBusinessKeywords

    private static let subscriptionCategoryKeywords =
        subscriptionExpenseAllKeywords
        + subscriptionIncomeKeywords

    /// Round55：訂閱訊息方向種類。訂閱費歸訂閱、
    /// 平台租金人工歸雜費，津貼平台工資歸薪金
    /// （唔入呢度）。
    private enum SubscriptionKind {
        case expense, income
    }

    /// 判斷訊息係邊種訂閱交易，唔係回 nil。企喺
    /// 訂戶角度：訂閱費品牌名裸簡寫係俾出去嘅
    /// 錢；訂閱退款跟返訂閱。健身會籍（娛樂）、
    /// 寬頻電話水電（家居）、超市會員（超市）、
    /// 龕位靈位（社交）、律師會（其他）、校友會
    /// 學會（教育）、同學會工會（社交）、月捐助
    /// 養（慈善雜費）、認購新股基金股票（投資其
    /// 他）、廣告收益直播打賞（副業薪金）、寵物
    /// 貓糧（雜費）、咖啡餐飲、美容化妝品、醫療
    /// 保險、學校學費、外傭、訂閱津貼平台工資
    /// （薪金）、信用卡還款全部唔入。商戶名優
    /// 先：惠康買訂閱卡、崇光買會員禮品照跟商戶
    /// 表。實付複合詞贏退款收入詞；退款複合詞贏
    /// 裸訂閱支出詞。平台收到訂閱費入賬係供應商
    /// 收入，冇付款字眼判做收入，分類嗰陣
    /// allowSupplierIncome 照跟訂閱。
    private static func subscriptionKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> SubscriptionKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "捐款", "月捐", "善款", "助養",
                               "籌款", "慈善",
                               "donation", "donate",
                               "股票", "基金", "新股", "認購",
                               "債券", "ipo", "證券", "股息",
                               "廣告收益", "youtube收益",
                               "頻道收益", "直播打賞",
                               "打賞收入", "副業",
                               "健身月費", "健身年費",
                               "健身會籍", "健身會員",
                               "會籍月費", "會籍年費",
                               "瑜伽", "普拉提",
                               "寬頻費", "寬頻月費",
                               "電話費", "手機月費",
                               "漫遊", "上網費", "電費",
                               "水費", "煤氣費", "管理費",
                               "差餉", "按揭", "供樓",
                               "超市會員", "超市", "街市",
                               "龕位", "靈位", "牌位",
                               "律師會", "校友會", "學會費",
                               "同學會", "工會會費",
                               "社團會費", "宗親會費",
                               "學校", "學費", "補習",
                               "外傭", "家傭", "工人姐姐",
                               "寵物", "貓糧", "狗糧", "獸醫",
                               "咖啡豆", "咖啡訂閱", "餐廳",
                               "外賣", "美容訂閱",
                               "化妝品訂閱", "醫療訂閱",
                               "診所訂閱", "保險", "保費",
                               "護照", "簽證", "移民",
                               "機票", "酒店", "旅行團",
                               "兌換", "八達通增值", "增值",
                               "婚禮", "婚宴", "喪禮",
                               "殯儀", "帛金", "醫院",
                               "診所", "藥房", "課程費",
                               "培訓費", "教材", "講座",
                               "聚會", "派對", "利是",
                               "交稅", "稅款", "強積金",
                               "貸款", "律師", "訴訟",
                               "搬屋", "迷你倉", "裝修",
                               "院舍", "護老", "入貨",
                               "檔租", "二手賣出",
                               "國泰君安", "自助餐"]
                       + subscriptionSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "星巴克", "麥當勞", "大家樂",
                               "茶餐廳", "咖啡", "港鐵",
                               "九巴", "中電", "港燈",
                               "水務署", "香港寬頻", "數碼通",
                               "煤氣公司", "豐澤", "百老匯",
                               "屈臣氏", "萬寧", "莎莎",
                               "淘寶", "京東", "崇光",
                               "hktvmall"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, subscriptionExpenseKeywords) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "訂閱實付", "續訂實付", "實付訂閱"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        // Round55：明講已付款賺回贈係俾錢支出，唔
        // 係收入（跟旅行修法一致）。
        if lower.contains("回贈"),
           containsAny(lower, ["已付款", "付款成功",
                               "已扣賬", "已扣款",
                               "扣賬", "扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "退款", "退回",
                                "credited"]),
           containsInsuranceKeyword(
               lower, subscriptionExpenseKeywords
                   + subscriptionIncomeKeywords) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, subscriptionIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "回贈", "refund"]),
           containsInsuranceKeyword(
               lower, subscriptionExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, subscriptionExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round55：分類按性質分——訂閱平台串流公司
    /// 租金人工雜費、其餘訂閱費品牌退款一律訂
    /// 閱。
    private static func subscriptionCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard subscriptionKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, subscriptionBusinessKeywords) {
            return .misc
        }
        return .subscription
    }

    /// Round56：香港租屋交租開支用詞（租金／交租／
    /// 房租／月租泛稱、公屋劏房套房唐樓村屋等住宅類
    /// 型、合租分租、租金連管理費包差餉、預繳續租），
    /// 唔開新分類，一律歸「家居水電」（同管理費／差
    /// 餉／供樓既有慣例一致）。以前裸「租金 HKD
    /// 15,000」「交租 HKD 15,000」「公屋租金」冇商
    /// 戶抽取、未知商戶＋轉賬待確認，租金退款／租金
    /// 津貼／寫字樓租金全 repo 零命中。唔用裸「租」
    /// 做關鍵字——租車交通、場地租用娛樂、學生宿舍
    /// 教育、迷你倉搬屋、檔租副業各跟原本慣例，只認
    /// 住宅租金複合詞同泛稱；英文 rent 用字界判斷，
    /// parent／current／rental 唔會誤中。
    private static let rentExpenseKeywords = [
        "租金開支", "租金支出", "租金費用", "租金費",
        "交租開支", "交租", "房租", "月租", "租金",
        "租屋開支", "租屋費用", "租屋", "租樓開支",
        "租樓", "住宅租金", "住屋租金", "房屋租金",
        "單位租金", "每月租金", "首月租金", "上期租金",
        "尾期租金", "預繳租金", "續租租金", "續租費",
        "租金差額", "加租差額", "租金連管理費",
        "租金包管理費", "租金包差餉", "合租租金",
        "分租租金", "夾租租金", "租約租金",
        "租屋登記", "租金登記",
        "公屋租金", "公屋月租", "簡約公屋租金",
        "過渡性房屋租金", "中轉屋租金", "臨屋租金",
        "房委會租金", "房協租金", "居屋租金",
        "私樓租金", "唐樓租金", "村屋租金",
        "洋樓租金", "劏房租金", "劏房租", "套房租金",
        "板間房租金", "床位租金", "籠屋租金",
        "天台屋租金",
        "rent expense", "monthly rent", "house rent",
        "apartment rent", "residential rent",
        "rent payment", "rental expense", "rent"
    ]

    /// Round56：寫字樓／商用物業租金係營運開支雜
    /// 費，唔係自己住屋租金——場地租金跟營運開支慣
    /// 例歸雜費（同商舖餐廳酒店租金一致，嗰啲喺
    /// rentKind 排除跟返各自主題）。
    private static let rentBusinessKeywords = [
        "寫字樓租金", "辦公室租金", "商用租金",
        "舖位租金", "地舖租金", "工廈租金",
        "廠房租金", "倉庫租金", "商業租金",
        "出租平台租金", "租務平台租金",
        "地產公司租金", "物業管理公司租金",
        "寫字樓月租", "辦公室月租",
        "office rent", "commercial rent"
    ]

    /// Round56：租金退款退回回贈、業主收租／出租收
    /// 入、室友夾租係收入，跟返開支分類「家居水
    /// 電」，唔當薪金（收租／租金收入跟 Round23 慣
    /// 例，呢度補退款同出租收入複合詞）。
    private static let rentIncomeKeywords = [
        "租金退款", "租金退回", "租金回贈",
        "租金費退款", "退租租金退款", "預繳租金退款",
        "多付租金退款", "業主退租金", "房租退款",
        "房租退回", "月租退款", "交租退款",
        "收租", "租金收入", "租客租金", "收到租金",
        "出租收入", "物業出租收入", "租務收入",
        "分租收入", "合租收入", "室友租金",
        "夾租收入",
        "rental income", "rent received",
        "rent refund", "rental refund"
    ]

    /// Round56：租金津貼補貼援助、房屋住屋津貼、地
    /// 產代理物業管理工資係收入，歸「薪金」；
    /// rentKind 排除，classify 另外認返薪金。以前租
    /// 金津貼／租金援助全 repo 零命中。業主收租唔入
    /// 呢度——嗰個係物業收入，跟返家居性質。
    private static let rentSalaryKeywords = [
        "租金津貼", "租金補貼", "租屋津貼",
        "房屋津貼", "住屋津貼", "租金援助",
        "租務津貼", "地產代理工資", "地產代理收入",
        "物業管理工資", "租務主任工資", "租務工資",
        "rent allowance", "housing allowance",
        "rental allowance", "rental subsidy"
    ]

    private static let rentExpenseAllKeywords =
        rentExpenseKeywords + rentBusinessKeywords

    private static let rentCategoryKeywords =
        rentExpenseAllKeywords + rentIncomeKeywords

    /// Round56：租金訊息方向種類。住宅租金歸家居、
    /// 商用租金歸雜費，津貼歸薪金（唔入呢度）。
    private enum RentKind {
        case expense, income
    }

    /// 判斷訊息係邊種租金交易，唔係回 nil。企喺租
    /// 客角度：租金交租裸簡寫係俾出去嘅錢；租金退
    /// 款收租跟返家居。供樓按揭（業主家居）、按金
    /// 迷你倉地產佣金打釐印（搬屋家居）、車位租車
    /// 的士車租（交通雜費）、學生宿舍（教育）、場
    /// 地租用（娛樂）、商舖餐廳酒店診所等商用租金
    /// （各主題雜費）、檔租工作室（副業雜費）、保
    /// 險、捐款、股票基金認購、廣告收益、院舍、婚
    /// 宴靈堂、輔具租借、租金津貼（薪金）、信用卡
    /// 還款全部唔入。商戶名優先：惠康買租屋用品照
    /// 跟商戶表。實付複合詞贏退款收入詞；退款複合
    /// 詞贏裸租金支出詞。業主收到租金入賬係供應商
    /// 收入，冇付款字眼判做收入，分類嗰陣
    /// allowSupplierIncome 照跟家居。
    private static func rentKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> RentKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "供樓", "按揭", "mortgage",
                               "租金按金", "租屋按金", "按金",
                               "押金", "迷你倉", "倉租", "租倉",
                               "地產佣金", "打釐印", "租約印花稅",
                               "搬屋", "交吉", "退租清潔",
                               "車位", "停車", "泊車", "租車",
                               "汽車租賃", "car rental",
                               "的士車租", "的士租金", "小巴租金",
                               "車隊租金",
                               "學生宿舍", "宿舍費", "宿費",
                               "場地租用", "羽毛球場", "網球場",
                               "壁球場", "乒乓球", "籃球場租",
                               "足球場租",
                               "酒店租金", "旅行社租金",
                               "航空公司租金", "餐廳租金",
                               "超市租金", "街市檔租",
                               "零售店租金", "店舖租金",
                               "商舖租金", "專櫃租金", "商場租金",
                               "百貨公司租金", "戲院租金",
                               "劇院租金", "ktv租金", "機舖租金",
                               "美容院租金", "髮廊租金",
                               "美甲店租金", "美容中心租金",
                               "診所租金", "醫院租金", "藥房租金",
                               "牙科診所租金", "中醫診所租金",
                               "寵物店租金", "獸醫診所租金",
                               "寵物美容店租金", "寵物酒店租金",
                               "派對場地租金", "聚會場地租金",
                               "培訓中心租金", "教育中心租金",
                               "補習中心租金", "語言中心租金",
                               "訂閱平台租金", "串流平台租金",
                               "軟件公司租金", "電訊舖租金",
                               "電話舖租金", "寬頻公司租金",
                               "電訊公司租金",
                               "檔租", "攤位租金", "攤位費",
                               "工作室租金", "共享工作空間",
                               "保險", "保費", "捐款", "月捐",
                               "慈善", "股票", "基金", "新股",
                               "認購", "證券", "房地產信託",
                               "廣告收益", "院舍", "婚宴",
                               "婚禮", "喪禮", "殯儀", "靈堂租用",
                               "輔具租借", "輪椅租借", "護理床",
                               "出租相機", "出租器材",
                               "兌換", "八達通增值", "增值",
                               "交稅", "稅款", "強積金", "貸款",
                               "律師", "訴訟"]
                       + rentSalaryKeywords) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "星巴克", "麥當勞", "大家樂",
                               "茶餐廳", "咖啡", "港鐵",
                               "九巴", "中電", "港燈",
                               "水務署", "香港寬頻", "數碼通",
                               "煤氣公司", "豐澤", "百老匯",
                               "屈臣氏", "萬寧", "莎莎",
                               "淘寶", "京東", "崇光",
                               "hktvmall", "ikea", "宜家"]
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, rentExpenseKeywords) {
            return nil
        }
        // Round56：轉賬俾業主個人、備註只寫裸「租
        // 金」照舊係轉賬＋家居（HKOvernight／Round12
        // 既有規格，唔可以俾租金覆寫做支出）；明講交
        // 租／公屋租金等複合詞先係租金支出。
        if containsAny(lower, ["收款人", "轉賬予", "轉帳予",
                               "付款予"]),
           containsAny(lower, ["轉賬成功", "轉帳成功"]),
           !containsAny(lower, ["交租", "租金開支",
                                "租金支出", "租金費用",
                                "公屋租金", "劏房租金",
                                "套房租金", "唐樓租金",
                                "村屋租金", "合租租金",
                                "分租租金", "住宅租金",
                                "每月租金", "預繳租金",
                                "續租費", "租金連管理費",
                                "寫字樓租金", "辦公室租金",
                                "商用租金", "租金退款",
                                "收租", "租金收入"]) {
            return nil
        }
        if containsInsuranceKeyword(lower, [
               "租金實付", "交租實付", "實付租金"]),
           containsAny(lower, ["實付", "已付款", "付款成功",
                               "已扣賬", "已扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "credited"]) {
            return .expense
        }
        // Round56：明講已付款賺回贈係俾錢支出，唔係
        // 收入（跟訂閱修法一致）。
        if lower.contains("回贈"),
           containsAny(lower, ["已付款", "付款成功",
                               "已扣賬", "已扣款",
                               "扣賬", "扣款"]),
           !containsAny(lower, ["已入賬", "已入帳",
                                "退款", "退回",
                                "credited"]),
           containsInsuranceKeyword(
               lower, rentExpenseKeywords
                   + rentIncomeKeywords) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, rentIncomeKeywords) {
            return .income
        }
        if containsAny(lower, ["退款", "退回", "回贈", "refund"]),
           containsInsuranceKeyword(
               lower, rentExpenseKeywords) {
            return .income
        }
        if containsInsuranceKeyword(
            lower, rentExpenseAllKeywords) {
            if !allowSupplierIncome,
               containsAny(lower, ["已入賬", "已入帳", "入賬",
                                   "入帳", "到賬", "到帳",
                                   "存入", "轉入", "收到",
                                   "收款", "收入", "credited",
                                   "received"]),
               !containsAny(lower, ["已付款", "付款成功",
                                    "已扣賬", "已扣款", "扣賬",
                                    "扣款", "自動轉賬",
                                    "轉賬成功", "轉帳成功"]) {
                return .income
            }
            return .expense
        }
        return nil
    }

    /// Round56：分類按性質分——寫字樓商用租金雜
    /// 費、其餘住宅租金交租退款收租一律家居水電。
    private static func rentCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard rentKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: true) != nil else {
            return nil
        }
        if containsInsuranceKeyword(
            lower, rentBusinessKeywords) {
            return .misc
        }
        return .home
    }

    /// Round57：香港薪金深挖（唔重複 Round15 稅務
    /// 強積金薪金嗰套：日薪時薪週薪、三糧、勤工獎
    /// 全勤獎、職津在職家庭津貼傷殘津貼、離職補償
    /// 工傷補償、年假假期薪酬、OT費、夜班輪班危險
    /// 駐外制服洗衣電話津貼、英文 overtime/severance
    /// /double pay 等）。以前日薪時薪週薪三糧勤工獎
    /// 全勤獎職津離職補償工傷補償 OT費同英文寫法全
    /// repo 零命中，入賬跌做其他／轉賬待確認，捷徑
    /// fallback title 更會當支出。分類按性質分，唔
    /// 開新分類——僱主／政府俾嘅收入一律薪金；僱主
    /// 俾出去嘅人工成本招聘費一律雜費；強積金供款
    /// 薪俸稅照舊其他、外傭人工家居、兼職人工雜
    /// 費、證券地產佣金跟返投資家居、人工智能唔係
    /// 人工、薪金貸款係債務唔係收入。
    private static let salaryIncomeKeywords = [
        "日薪", "時薪", "週薪", "三糧",
        "勤工獎", "全勤獎", "表現花紅", "績效獎金",
        "職津", "在職家庭津貼", "傷殘津貼",
        "離職補償", "工傷補償",
        "年假薪酬", "假期薪酬", "ot費",
        "加班津貼", "夜班津貼", "輪班津貼",
        "危險津貼", "駐外津貼", "制服津貼",
        "洗衣津貼", "電話津貼", "停工津貼",
        "病假津貼", "疾病津貼",
        "薪金收入", "工資收入", "花紅收入",
        "overtime pay", "severance pay",
        "long service payment",
        "payment in lieu of notice",
        "maternity pay", "sick pay",
        "holiday pay", "double pay",
        "attendance bonus", "13th month"
    ]

    /// Round57：僱主俾出去嘅人工成本／薪金支出／招
    /// 聘獵頭費係營運開支雜費，唔係自己收入——以前
    /// 「薪金支出／人工成本」有「薪金」字眼會判做收
    /// 入，支出統計完全見唔到。員工薪金唔入呢度：
    /// 嗰個係自己份糧（Round46 既有規格）。
    private static let salaryBusinessKeywords = [
        "人工成本", "薪金支出", "工資支出",
        "人工支出", "員工人工", "外判人工",
        "招聘費", "獵頭費", "招聘廣告費",
        "staff cost", "recruitment fee"
    ]

    private static let salaryCategoryKeywords =
        salaryIncomeKeywords + salaryBusinessKeywords

    /// Round57：薪金訊息方向種類。收入歸薪金、僱主
    /// 人工成本歸雜費。
    private enum SalaryKind {
        case income, expense
    }

    /// 判斷訊息係邊種薪金交易，唔係回 nil。企喺打
    /// 工仔角度：薪金工資出糧花紅津貼裸簡寫係收返
    /// 嚟嘅錢；人工成本招聘費係俾出去。強積金供款
    /// 薪俸稅（其他）、外傭姐姐人工（家居）、兼職
    /// 人工（雜費既有）、證券股票地產佣金（投資家
    /// 居）、保險保費、捐款、租金訂閱、人工智能、
    /// 薪金貸款出糧貸款（債務）、信用卡還款全部唔
    /// 入。商戶名優先：惠康買薪金用品照跟商戶表。
    /// 糧單同時寫扣除強積金／薪俸稅嗰陣唔入呢度，
    /// 方向金額照舊跟 Round15 實收規格。轉賬俾個
    /// 人、備註只寫「薪金」照舊轉賬（跟租金規格，
    /// 唔可以俾薪金覆寫做收入）。
    private static func salaryKind(
        in lower: String, merchantLower: String = "",
        allowSupplierIncome: Bool = false
    ) -> SalaryKind? {
        if containsAny(lower, ["信用卡還款", "還卡數", "找卡數",
                               "card repayment",
                               "強積金", "mpf", "積金易",
                               "薪俸稅", "salaries tax",
                               "交稅", "稅款", "暫繳稅",
                               "供樓", "按揭", "mortgage",
                               "外傭", "姐姐人工", "傭工",
                               "domestic helper",
                               "兼職人工", "人工智能",
                               "薪金貸款", "出糧貸款",
                               "貸款", "證券佣金",
                               "股票佣金", "地產佣金",
                               // GH336：平台佣金／平台抽佣係
                               // gig 營運開支（雜費）、寄賣佣金
                               // 係副業開支（雜費），唔係自己收
                               // 佣金收入——以前 salaryKeywords
                               // 裸「佣金」經 salaryCategory 預檢
                               // 搶先過 Round21 gig 預檢，分類
                               // 變薪金。同證券／地產佣金一樣
                               // 喺度排除，交返 gig／副業判斷。
                               "平台佣金", "平台抽佣",
                               "寄賣佣金",
                               // GH343：副業課程／副業書係
                               // 教育支出——salaryKeywords
                               // 包裸「副業」（副業收入），
                               // 明講已付款嗰陣 salaryKind
                               // 判 expense，salaryCategory
                               // 歸雜費，搶走教育分類。
                               "副業課程", "副業書",
                               "網店課程", "代購課程",
                               "side hustle course",
                               // GH353：副業開支／支出／成本係
                               // Round32 營運開支歸雜費——
                               // salaryKeywords 包裸「副業」，
                               // 冇排除嗰陣 salaryCategory 預檢
                               // 行先過副業預檢，裸商戶名判收入
                               // 薪金（run353 Round32 紅）。同
                               // 副業課程一樣喺度排除，交返
                               // sideHustleKind 判支出。
                               "副業開支", "副業支出", "副業成本",
                               "股票", "基金認購", "新股",
                               "保費", "捐款", "月捐",
                               "慈善", "租金", "交租",
                               "訂閱費", "兌換", "增值",
                               "出糧戶口迎新", "迎新優惠",
                               // Round60 sweep：出糧戶口
                               // 獎賞／回贈、welcome bonus
                               // 係銀行俾嘅錢歸其他，唔俾
                               // 出糧／bonus 薪金字眼搶做
                               // 薪金分類（parse 同
                               // category() 要一致）。
                               "出糧戶口獎賞", "出糧戶口回贈",
                               "welcome bonus",
                               "account opening bonus"]) {
            return nil
        }
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "便利店",
                               "7-eleven", "7-11", "circle k",
                               "星巴克", "麥當勞", "大家樂",
                               "茶餐廳", "咖啡", "港鐵",
                               "九巴", "中電", "港燈",
                               "水務署", "香港寬頻", "數碼通",
                               "煤氣公司", "豐澤", "百老匯",
                               "屈臣氏", "萬寧", "莎莎",
                               "淘寶", "京東", "崇光",
                               "hktvmall", "ikea", "宜家"]
        // Round58 sweep 修 Round57：零售品牌＋薪金工
        // 資複合詞（惠康薪金／麥當勞工資／九巴工資）
        // 係員工收入，唔俾零售商戶優先搶走；商戶名
        // 本身冇薪金字眼（惠康買薪金用品）照舊 nil。
        if containsAny(merchantLower, retailMerchants),
           !containsInsuranceKeyword(
               merchantLower, salaryKeywords) {
            return nil
        }
        if containsAny(lower, ["收款人", "轉賬予", "轉帳予",
                               "付款予"]),
           containsAny(lower, ["轉賬成功", "轉帳成功"]),
           !containsAny(lower, ["薪金收入", "工資收入",
                                "花紅收入", "人工成本",
                                "薪金支出", "招聘費"]) {
            return nil
        }
        if containsInsuranceKeyword(
            lower, salaryBusinessKeywords) {
            return .expense
        }
        if containsInsuranceKeyword(
            lower, salaryIncomeKeywords) {
            return .income
        }
        // Round57：核心薪金用詞（薪金／工資／出糧／
        // 月薪／花紅／雙糧／佣金／津貼…）裸簡寫係收
        // 入；明講已付款／已扣賬又冇入賬字眼先係僱
        // 主俾錢支出。salaryKeywords 本身包埋各主題
        // 津貼工資，嗰啲主題 Kind 排喺前面已先判，
        // 呢度係最後覆寫，唔會搶走退款分類。
        if containsAny(lower, salaryKeywords) {
            // GH354：津貼明講已付款係政府／僱主俾出俾
            // 用戶（護老者津貼／學生津貼／移民津貼），
            // 歸薪金收入，唔係僱主俾人工嗰種支出——以
            // 前 salaryCategory 預檢排喺護老／搬屋／移民
            // 津貼檢查之前，「護老者津貼已付款」分類跌
            // 做雜費（run354 Round35:464 紅）。外傭膳食
            // 津貼上面已排除（外傭），照歸家居支出；花
            // 紅／薪金已付款冇津貼字眼，照舊支出雜費。
            if !allowSupplierIncome,
               containsAny(lower, ["已付款", "付款成功",
                                   "已扣賬", "已扣款",
                                   "扣賬", "扣款"]),
               !containsAny(lower, ["津貼", "allowance"]),
               !containsAny(lower, ["已入賬", "已入帳",
                                    "入賬", "入帳",
                                    "存入", "到帳",
                                    "credited", "received"]) {
                return .expense
            }
            return .income
        }
        return nil
    }

    /// Round57：分類按性質分——人工成本招聘費雜
    /// 費、其餘薪金花紅津貼一律薪金。
    private static func salaryCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        guard let kind = salaryKind(
            in: lower, merchantLower: merchantLower,
            allowSupplierIncome: false) else {
            return nil
        }
        return kind == .expense ? .misc : .salary
    }

    /// Round58：香港信用卡深挖（唔重複 Round30 還
    /// 卡數貸款財務費用嗰套：簽帳碌卡刷卡消費、信
    /// 用卡年費 annual fee、信用卡利息財務費逾期
    /// 利息遲還費超額費用海外簽賬手續費、現金回贈
    /// 簽賬回贈 cashback、積分兌換現金回贈／禮券、
    /// 年費退回、自動還款全數找數、預借現金現金透
    /// 支 cash advance、簽賬分期）。以前簽帳碌卡全
    /// repo 零命中、信用卡年費俾年費搶做訂閱、信
    /// 用卡利息俾裸「利息」判收入、現金回贈裸簡寫
    /// 俾推廣判斷吞咗、預借現金入賬當收入爆數、自
    /// 動還款全數找數冇還款字眼變待確認、信用額度
    /// 截數日到期還款日通知當交易入帳。分類一律
    /// 「其他」，唔開新分類；零售商戶簽帳回贈照跟
    /// 商戶、信用卡捐款照慈善、八達通增值照交通。
    private static let creditCardSpendingKeywords = [
        "簽帳消費", "碌卡消費", "刷卡消費",
        "信用卡消費", "信用卡簽賬", "信用卡簽帳",
        "簽帳", "碌卡", "刷卡",
        "credit card purchase", "card purchase"
    ]

    /// Round58：信用卡年費／利息／財務費／遲還超
    /// 額／海外簽賬手續費係借貸成本支出，歸「其
    /// 他」。唔用裸「年費／利息」：健身會籍年費訂
    /// 閱、存款利息收入各跟原本規格，只認信用卡複
    /// 合詞同結單英文 annual fee。
    private static let creditCardFeeKeywords = [
        "信用卡年費", "卡年費", "credit card annual fee",
        "annual fee", "信用卡利息", "財務費",
        "逾期利息", "遲還費", "遲繳利息",
        "超額費用", "超限費", "海外簽賬手續費",
        "外幣交易手續費", "預借現金手續費",
        "預借現金利息", "late charge", "finance fee",
        // Round59 sweep 修 Round58：現金透支利息／手
        // 續費同英文 cash advance fee/interest 係費
        // 用支出，唔俾現金透支／cash advance 本金表
        // 搶做轉賬（跟 Round30 debt 費用表一致）。
        "現金透支利息", "現金透支手續費",
        "cash advance fee", "cash advance interest"
    ]

    /// Round58：現金回贈／簽賬回贈／積分兌換現金
    /// 回贈／年費退回係銀行俾返嘅錢，收入歸「其
    /// 他」。唔用裸「回贈」：超市餐飲購物回贈跟返
    /// 各自分類，只認信用卡回贈複合詞同 cashback。
    private static let creditCardIncomeKeywords = [
        "現金回贈", "簽賬回贈", "簽帳回贈",
        "信用卡回贈", "回贈入賬", "積分兌換現金",
        "積分兌換回贈", "年費退回", "退回年費",
        "年費退款", "cashback", "cash back"
    ]

    /// Round58：自動還款／全數找數係銀行→信用卡
    /// 轉賬，唔係支出（簽賬嗰陣已入支出）。還卡數
    /// 信用卡還款喺 Round30 debt 表，呢度補冇「還
    /// 款」字眼嘅找數／自動還款寫法。
    private static let creditCardRepaymentKeywords = [
        "信用卡自動還款", "自動轉賬還款", "自動還款",
        // Round61 sweep：錢包轉帳還信用卡係還款轉賬。
        "還信用卡", "信用卡還款",
        "全數找數", "自動找數", "credit card payment",
        "credit card autopay"
    ]

    /// Round58：預借現金／現金透支本金係信用卡→
    /// 銀行轉賬，唔係收入亦唔係支出；手續費利息喺
    /// 費用表先判，之後還款再轉賬，唔雙重計算。
    private static let creditCardCashAdvanceKeywords = [
        "預借現金", "現金透支", "信用卡提現",
        "cash advance"
    ]

    /// Round58：簽賬分期／商戶分期供款係支出，歸
    /// 「其他」（分期付款本身喺 Round30 debt 表，
    /// 呢度補簽賬分期寫法，方向覆寫排最後唔俾還款
    /// 字眼拗做轉賬）。
    private static let creditCardInstallmentKeywords = [
        "簽賬分期", "簽帳分期", "商戶分期",
        "分期首期", "分期計劃供款", "信用卡分期供款"
    ]

    /// Round58：積分兌換禮券／里數唔係現金收支，
    /// 轉賬＋其他待確認（跟積分兌換機票先例）；積
    /// 分兌換現金回贈入賬喺收入表先判。
    private static let creditCardPointsKeywords = [
        "積分兌換禮券", "積分兌換現金券",
        "里數兌換", "積分兌換"
    ]

    private static let creditCardExpenseKeywords =
        creditCardSpendingKeywords + creditCardFeeKeywords
        + creditCardRepaymentKeywords
        + creditCardCashAdvanceKeywords
        + creditCardInstallmentKeywords
        + creditCardPointsKeywords

    private static let creditCardCategoryKeywords =
        creditCardExpenseKeywords + creditCardIncomeKeywords

    /// Round58：信用卡訊息方向種類，全部歸「其他」。
    private enum CreditCardKind {
        case spending, fee, income, repayment
        case cashAdvance, installment, pointsTransfer
    }

    /// 判斷訊息係邊種信用卡交易，唔係回 nil。次序
    /// 重要：費用／收入贏預借現金同簽帳（預借現金
    /// 手續費係費用、簽帳回贈係收入）、分期贏簽帳
    /// （簽賬分期係供款）、還款贏簽帳。零售商戶優
    /// 先：惠康太興簽帳／現金回贈照跟商戶分類，唔
    /// 入呢度；年費財務費用還款預借現金唔受零售排
    /// 除（聯營卡年費照其他）。信用卡捐款／月捐／
    /// 八達通增值／按揭貸款自動還款全部唔入。
    private static func creditCardKind(
        in lower: String, merchantLower: String = ""
    ) -> CreditCardKind? {
        if containsAny(lower, ["捐款", "月捐", "八達通增值",
                               "octopus top", "按揭", "供樓",
                               "mortgage"]) {
            return nil
        }
        if containsAny(lower, ["貸款", "loan"]),
           !containsAny(lower, ["信用卡", "credit card"]) {
            return nil
        }
        // CI 修復：外賣平台同零售商戶一樣，簽賬／可享回贈照跟
        // 商戶（餐飲支出），唔俾「現金回贈」搶做信用卡收入。
        // GH334：買餸（超市）／電器（購物）泛稱同超市／街市
        // 一樣係零售，信用卡簽賬照跟性質分類，唔俾簽賬表喺
        // parse 最後覆寫做其他（Round17 買餸／家用電器）。
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "買餸", "電器",
                               "便利店", "7-eleven",
                               "keeta", "foodpanda", "food panda",
                               "deliveroo", "uber eats",
                               "7-11", "circle k", "星巴克",
                               "麥當勞", "大家樂", "太興",
                               "茶餐廳", "咖啡", "港鐵",
                               "九巴", "誠品", "書店",
                               "屈臣氏", "萬寧", "莎莎",
                               "ikea", "宜家", "淘寶",
                               "amazon", "豐澤", "hktvmall",
                               "崇光", "中電", "港燈"]
        let isRetail = containsAny(merchantLower, retailMerchants)
            || containsAny(lower, retailMerchants)
        // Round59 sweep 修 Round58：訂閱／會員年費退
        // 款退回、品牌 annual fee／現金回贈係訂閱收
        // 支，唔俾年費退回／annual fee／現金回贈搶
        // 做其他；明講信用卡年費／回贈／還款／預借
        // 現金先入呢度。健身／會籍／龕位／律師會年
        // 費退回各跟原本分類，唔入呢度。
        if subscriptionKind(in: lower,
                            merchantLower: merchantLower) != nil,
           !containsAny(lower, ["信用卡年費", "信用卡利息",
                                "信用卡回贈", "信用卡自動還款",
                                "預借現金", "自動還款",
                                "全數找數"]) {
            return nil
        }
        if containsAny(lower, ["健身年費", "會籍年費",
                               "龕位年費", "律師會年費",
                               "校友會年費", "學會年費"]),
           !containsAny(lower, ["信用卡", "credit card"]) {
            return nil
        }
        // Round59 sweep：年費／財務費用／簽帳津貼補
        // 貼係僱主收入歸薪金，唔俾費用／簽帳表搶做
        // 支出（salaryKind 另外認返）。
        if containsAny(lower, ["年費津貼", "年費補貼",
                               "財務費用津貼", "信用卡津貼",
                               "簽帳津貼", "簽賬津貼",
                               "還款津貼"]) {
            return nil
        }
        // Round66 Mox regression：「交易已完成並可賺取
        // 現金回贈，你已在 Hutchison Telecom 消費
        // HKD 148，可獲 1% CashBack」金額係消費額，
        // 回贈只係可獲／賺取未入賬，唔俾 cashback 表
        // 搶做信用卡收入，跟返商戶支出分類；真回贈
        // 入賬有已入賬／收到／credited，照舊收入。
        if containsAny(lower, ["回贈", "cashback", "cash back"]),
           containsAny(lower, ["可獲", "可享", "將獲", "賺取",
                               "賺得", "已享"]),
           containsAny(lower, ["消費", "簽賬", "簽帳",
                               "已付款", "付款成功"]),
           !containsAny(lower, ["已入賬", "已入帳", "收到",
                                "退款", "退回", "credited"]) {
            return nil
        }
        // Round59 sweep：還款／找數／年費／財務費用
        // ／分期回贈退款退回係銀行俾返嘅錢，收入歸
        // 其他，唔俾還款轉賬／費用支出搶走（跟
        // Round30 還款回贈收入一致）；明講已付款／
        // 已扣賬賺回贈嗰陣金額係俾出去嗰筆，照舊跟
        // 原本種類。
        let paidEarningCashback = lower.contains("回贈")
            && containsAny(lower, ["已付款", "付款成功",
                                   "已扣賬", "已扣款",
                                   "扣賬", "扣款"])
            && !containsAny(lower, ["已入賬", "已入帳",
                                    "退款", "退回",
                                    "credited"])
        if containsAny(lower, ["回贈", "退款", "退回",
                               "refund"]),
           !paidEarningCashback,
           containsAny(lower, creditCardFeeKeywords
               + creditCardRepaymentKeywords
               + creditCardCashAdvanceKeywords
               + creditCardInstallmentKeywords
               + ["還款", "找數", "分期供款",
                  "分期付款"]) {
            return isRetail ? nil : .income
        }
        if containsAny(lower, creditCardFeeKeywords) {
            return .fee
        }
        if containsAny(lower, creditCardIncomeKeywords) {
            return isRetail ? nil : .income
        }
        if containsAny(lower, creditCardCashAdvanceKeywords) {
            return .cashAdvance
        }
        if containsAny(lower, creditCardRepaymentKeywords) {
            return .repayment
        }
        if containsAny(lower, creditCardInstallmentKeywords) {
            return .installment
        }
        if containsAny(lower, creditCardPointsKeywords) {
            return .pointsTransfer
        }
        if containsAny(lower, creditCardSpendingKeywords) {
            return isRetail ? nil : .spending
        }
        return nil
    }

    /// Round58：信用卡分類一律「其他」。
    private static func creditCardCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        creditCardKind(in: lower, merchantLower: merchantLower) != nil
            ? .other : nil
    }

    /// Round59：香港銀行收費／FPS深挖（戶口月費低
    /// 結餘費跨行提款費電匯手續費支票簿費退票費外
    /// 幣兌換差價、FPS轉數快轉帳、入票支票存入、
    /// 活期定期利息、銀行回贈開戶獎賞；自動轉帳失
    /// 敗／結餘通知錢未郁唔入帳）。以前戶口月費俾
    /// 月費訂閱搶、低結餘費俾結餘判斷吞、退票費俾
    /// 「退票」失敗字眼吞、入票冇商戶變待確認、銀
    /// 行回贈開戶獎賞裸簡寫俾推廣吞、FPS轉帳冇方
    /// 向詞變待確認。分類一律「其他」，唔開新分類；
    /// FPS商戶付款照商戶、FPS收款照收入、薪金租
    /// 金捐款轉帳照各自輪次。
    private static let bankFeeKeywords = [
        "銀行收費", "銀行手續費", "戶口月費", "帳戶月費",
        "賬戶月費", "戶口管理費", "帳戶管理費", "低結餘費",
        "低結餘收費", "結餘不足費", "結餘不足收費",
        "跨行提款費", "跨行提款手續費", "櫃員機提款費",
        "提款手續費", "電匯手續費", "電匯費", "匯款手續費",
        "支票簿費", "支票簿收費", "支票手續費", "退票費",
        "退票手續費", "外幣兌換差價", "兌換差價",
        "轉賬手續費", "轉帳手續費", "轉數快手續費",
        "fps手續費", "自動轉賬手續費", "自動轉帳手續費",
        "bank charge", "bank fee", "service charge",
        "account monthly fee", "monthly account fee",
        "low balance fee", "atm withdrawal fee",
        "telegraphic transfer fee", "cheque book fee",
        "returned cheque fee", "fx spread"
    ]

    /// Round59：FPS轉帳本金係轉賬唔係消費；只認明
    /// 確轉帳複合詞，唔用裸「轉數快／fps」：收款係
    /// 收入、商戶付款係支出，各跟既有規格。
    private static let bankFPSTransferKeywords = [
        "轉數快轉帳", "轉數快轉賬", "轉數快轉出",
        "fps轉帳", "fps轉賬", "fps transfer",
        "faster payment transfer"
    ]

    /// Round59：入票／支票存入係收入歸「其他」；開
    /// 出支票係支出方向詞唔入呢度，支票退票失敗通
    /// 知上面已先忽略。
    private static let bankChequeDepositKeywords = [
        "入票", "支票存入", "存入支票", "支票入賬",
        "支票入帳", "cheque deposit", "check deposit",
        "cheque credited"
    ]

    /// Round59：活期／定期／存款利息係收入歸「其
    /// 他」。唔用裸「利息」：信用卡／按揭／孖展利息
    /// 係支出，各跟原本規格。
    private static let bankInterestIncomeKeywords = [
        "活期利息", "定期利息", "定期存款利息",
        "存款利息", "儲蓄利息", "利息收入", "到期利息",
        "interest income", "deposit interest",
        "savings interest", "time deposit interest"
    ]

    /// Round59：銀行回贈／開戶獎賞／迎新獎賞入賬係
    /// 銀行俾嘅錢，收入歸「其他」。唔用裸「回贈／
    /// 獎賞」：超市餐飲信用卡回贈各跟分類。
    private static let bankIncomeKeywords = [
        "銀行回贈", "開戶獎賞", "開戶回贈", "迎新獎賞",
        "迎新回贈", "戶口回贈", "存款回贈", "出糧戶口獎賞",
        "welcome bonus", "account opening bonus"
    ]

    /// Round60 sweep：戶口月費／手續費回贈係銀行
    /// 俾返嘅錢，收入字眼要認得複合詞（裸「回贈」
    /// 唔入通用收入表，looksLikeIncome 認唔到）。
    private static let bankFeeRefundKeywords = [
        "戶口月費回贈", "帳戶月費回贈", "賬戶月費回贈",
        "銀行收費回贈", "銀行手續費回贈", "手續費回贈",
        "低結餘費回贈", "跨行提款費回贈", "電匯手續費回贈",
        "支票簿費回贈", "退票費回贈", "轉賬手續費回贈",
        "轉帳手續費回贈", "轉數快手續費回贈",
        "外幣兌換差價回贈", "月費回贈", "轉數快轉帳回贈",
        "轉數快轉賬回贈"
    ]

    private static let bankFeesExpenseKeywords =
        bankFeeKeywords + bankFPSTransferKeywords

    private static let bankFeesIncomeKeywords =
        bankChequeDepositKeywords + bankInterestIncomeKeywords
        + bankIncomeKeywords + bankFeeRefundKeywords

    private static let bankFeesCategoryKeywords =
        bankFeesExpenseKeywords + bankFeesIncomeKeywords

    /// Round59：銀行訊息方向種類，全部歸「其他」。
    private enum BankFeesKind {
        case fee, fpsTransfer, chequeDeposit
        case interestIncome, bankIncome
    }

    /// 判斷訊息係邊種銀行交易，唔係回 nil。次序重
    /// 要：收費贏FPS同入票（轉數快手續費／退票費係
    /// 費用）、利息贏回贈。FPS排除收款／商戶付款／
    /// 零售商戶／薪金租金捐款還款增值，入票排除薪
    /// 金租金支票（照各自收入分類）。
    /// CI 修復：FPS 商戶付款寫法「轉數快付款 HKD 52，
    /// 收款人：金華茶餐廳」係俾商戶嘅支出——「收款人」
    /// 係標籤唔係收款證據，唔好俾各 Kind 供應商收入
    /// 判斷（收款字眼＋冇已付款排除）拗做收入。退款／
    /// 收到／已入賬／向你付款照舊收入，唔入呢度。
    /// Parser round5：「轉數快 x 銀聯二維碼支付」
    /// 寫法——轉數快／FPS 同銀聯／UnionPay 同時出現，
    /// 或者銀聯二維碼／UnionPay QR。呢個服務係掃商戶
    /// 二維碼、經轉數快由銀行戶口即時扣賬，係商戶
    /// 支出，唔係轉賬俾人、唔係碌卡。
    private static func isFPSUnionPayQRWording(_ lower: String) -> Bool {
        let fps = containsAny(lower, ["轉數快", "fps",
                                      "faster payment"])
        let unionPay = containsAny(lower, ["銀聯", "unionpay"])
        return fps && unionPay
    }

    /// 銀聯二維碼／UnionPay QR 寫法（唔一定要提
    /// 轉數快）：掃碼俾商戶一樣係商戶支出，服務
    /// 公告一樣唔入帳；但戶口推斷要見到轉數快先
    /// 判銀行戶口扣賬，裸銀聯二維碼可能係綁卡。
    private static func isUnionPayQRWording(_ lower: String) -> Bool {
        containsAny(lower, ["銀聯", "unionpay"])
            && containsAny(lower, ["二維碼", "qr code",
                                   "qr支付", "qr付款",
                                   "qr payment", "掃碼"])
    }

    /// Parser round5：轉數快 x 銀聯服務推出／上限
    /// 公告（2026-12-14 推出、每筆 HK$8,000／每日
    /// HK$10,000 上限）係通知，金額係限額唔係交易，
    /// 唔好入帳爆數；真付款成功訊息有明確完成字眼，
    /// caller 會豁免，照常入支出。
    private static func isFPSUnionPayServiceNotice(
        _ lower: String
    ) -> Bool {
        (isFPSUnionPayQRWording(lower)
            || isUnionPayQRWording(lower))
            && containsAny(lower, ["推出", "即將", "將於",
                                   "上限", "限額", "每日限",
                                   "每筆限", "launch",
                                   "coming soon", "daily limit",
                                   "per transaction limit",
                                   "transaction limit"])
    }

    private static func isFPSMerchantPayment(_ lower: String) -> Bool {
        let incomeWording = containsAny(
            lower, ["退款", "退回", "refund",
                    "收到", "已入賬", "已入帳",
                    "向你付款", "收款成功",
                    "credited", "received"])
        if incomeWording { return false }
        if lower.contains("收款人")
            && containsAny(lower, ["轉數快付款", "fps付款",
                                   "轉數快支付", "fps支付",
                                   "已付款", "付款成功"]) {
            return true
        }
        // Parser round5：轉數快 x 銀聯二維碼掃碼俾
        // 商戶，冇「收款人」標籤都係商戶支出，唔好
        // 俾「轉數快」字眼拗做轉賬或者待確認。
        return (isFPSUnionPayQRWording(lower)
                || isUnionPayQRWording(lower))
            && containsAny(lower, ["付款", "支付", "payment",
                                   "paid", "已扣賬", "扣賬",
                                   "debited"])
    }

    /// Parser round9：PPS（繳費靈）／EPS（易辦事）／
    /// ATM（櫃員機）繳費渠道。英文縮寫要字界，唔好
    /// 俾 steps／atmosphere 入面嘅子字串誤中。
    private static func hasBillPaymentChannel(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, ["繳費靈", "易辦事"]) {
            return true
        }
        guard let regex = try? NSRegularExpression(
            pattern: "(?<![a-z])(pps|eps|atm)(?![a-z])",
            options: []) else { return false }
        return regex.firstMatch(
            in: lower,
            range: NSRange(location: 0,
                           length: (lower as NSString).length)
        ) != nil
            || (lower.contains("櫃員機")
                && containsAny(lower, ["繳費", "繳付",
                                       "付款", "支付"]))
    }

    /// Parser round9：渠道繳費完成訊息（繳費成功／
    /// 付款成功／已扣賬／bill payment ... debited）。
    /// 淨係提渠道名冇完成字眼唔算，服務公告下面判。
    private static func isBillPaymentChannelCompleted(
        _ lower: String
    ) -> Bool {
        hasBillPaymentChannel(lower)
            && containsAny(lower,
                           ["繳費成功", "繳付成功", "已繳費",
                            "已繳付", "付款成功", "支付成功",
                            "已付款", "已扣賬", "已扣款",
                            "扣賬成功", "交易成功",
                            "bill payment successful",
                            "payment successful",
                            "paid successfully", "debited"])
    }

    /// Parser round9：PPS／EPS／ATM 服務公告（暫停
    /// 服務／繳費上限／提款上限／系統維護／即將推出）
    /// 金額係限額唔係交易，唔入帳；真繳費完成訊息
    /// caller 會用明確完成字眼豁免。
    private static func isBillPaymentServiceNotice(
        _ lower: String
    ) -> Bool {
        hasBillPaymentChannel(lower)
            && containsAny(lower,
                           ["暫停服務", "服務暫停", "系統維護",
                            "繳費上限", "提款上限", "每日上限",
                            "每筆上限", "上限為", "限額為",
                            "即將推出", "推出全新",
                            "service suspended",
                            "maintenance", "daily limit",
                            "transaction limit"])
    }

    private static func bankFeesKind(
        in lower: String, merchantLower: String = ""
    ) -> BankFeesKind? {
        // Round60 sweep：戶口月費／銀行手續費津貼補
        // 貼係僱主俾嘅錢歸薪金，唔俾收費表搶做支出
        // （跟信用卡年費津貼一致，salaryKind 認返）。
        if containsAny(lower, bankFeeKeywords),
           containsAny(lower, ["津貼", "補貼", "allowance"]) {
            return nil
        }
        // Round60 sweep：收費／FPS轉帳回贈退款退回
        // 係銀行俾返嘅錢，收入歸其他，唔俾收費支出
        // ／FPS轉賬搶走（跟信用卡年費回贈一致）；明
        // 講已付款／已扣賬賺回贈嗰陣金額係俾出去嗰
        // 筆，照舊收費。
        let paidEarningCashback = lower.contains("回贈")
            && containsAny(lower, ["已付款", "付款成功",
                                   "已扣賬", "已扣款",
                                   "扣賬", "扣款"])
            && !containsAny(lower, ["已入賬", "已入帳",
                                    "退款", "退回",
                                    "credited"])
        if containsAny(lower, ["回贈", "退款", "退回",
                               "refund"]),
           !paidEarningCashback,
           containsAny(lower, bankFeeKeywords
               + bankFPSTransferKeywords) {
            return .bankIncome
        }
        if containsAny(lower, bankFeeKeywords) {
            return .fee
        }
        if containsAny(lower, bankInterestIncomeKeywords) {
            return .interestIncome
        }
        if containsAny(lower, bankIncomeKeywords) {
            return .bankIncome
        }
        if containsAny(lower, bankChequeDepositKeywords) {
            // Round60 sweep：花紅雙糧獎金佣金津貼入
            // 票係僱主出糧歸薪金，唔俾入票搶做其他
            // （跟薪金支票一致）。
            if containsAny(lower, ["薪金", "工資", "出糧",
                                   "月薪", "薪酬", "花紅",
                                   "雙糧", "獎金", "佣金",
                                   "津貼", "租金", "收租",
                                   "salary", "payroll",
                                   "bonus", "allowance",
                                   "wages"]) {
                return nil
            }
            return .chequeDeposit
        }
        if containsAny(lower, bankFPSTransferKeywords) {
            // Round60 sweep：花紅佣金津貼 FPS 係僱
            // 主出糧歸薪金、收租 FPS 係業主收入歸家
            // 居、還卡數 FPS 係銀行→信用卡轉賬，唔
            // 俾 FPS 轉帳搶做其他轉賬。
            if containsAny(lower, ["收到", "付款人",
                                   "received", "薪金", "工資",
                                   "出糧", "月薪", "薪酬",
                                   "花紅", "雙糧", "獎金",
                                   "佣金", "津貼", "租金",
                                   "交租", "收租", "捐款",
                                   "月捐", "還款", "還卡數",
                                   "找卡數", "增值", "八達通",
                                   "octopus", "學費", "保費",
                                   "salary", "payroll",
                                   "bonus", "allowance",
                                   "wages"]) {
                return nil
            }
            let retailMerchants = ["惠康", "百佳", "一田", "超市",
                                   "街市", "便利店", "7-eleven",
                                   "星巴克", "麥當勞", "大家樂",
                                   "太興", "茶餐廳", "咖啡",
                                   "港鐵", "九巴", "誠品",
                                   "屈臣氏", "萬寧", "莎莎",
                                   "ikea", "宜家", "淘寶",
                                   "amazon", "豐澤", "hktvmall",
                                   "崇光", "中電", "港燈"]
            if containsAny(merchantLower, retailMerchants)
                || containsAny(lower, retailMerchants) {
                return nil
            }
            return .fpsTransfer
        }
        return nil
    }

    /// Round59：銀行分類一律「其他」。
    private static func bankFeesCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        bankFeesKind(in: lower, merchantLower: merchantLower) != nil
            ? .other : nil
    }

    /// Round59：退票費係真扣咗嘅費用，唔係支票退票
    /// 失敗通知；有失敗／未能／支票退票字眼就唔豁
    /// 免，照忽略。
    private static func isBankFeeCharge(_ lower: String) -> Bool {
        bankFeesKind(in: lower) == .fee
            && !containsAny(lower, ["失敗", "未能", "支票退票",
                                    "退票通知", "failed"])
    }

    /// Round60：香港電子錢包增值 vs 消費深挖（八達通
    /// 增值自動增值、AlipayHK／PayMe／WeChat Pay HK
    /// 增值充值提現轉帳俾朋友、錢包付款商戶消費、政
    /// 府電子消費券、積分回贈入錢包）。以前充值／提
    /// 現／朋友轉帳冇方向詞變支出或待確認、消費券俾
    /// 「消費」判支出或購物、回贈入錢包裸簡寫俾推廣
    /// 吞。增值提現朋友轉帳係自己錢搬移當轉賬（商戶
    /// 消費嗰筆先係支出）；消費券回贈係外部收入歸
    /// 「其他」，唔係薪金；錢包付款零售商戶照跟商戶
    /// 分類，唔入呢度。八達通增值照舊交通轉賬。
    private static let eWalletBrandKeywords = [
        "alipayhk", "alipay", "支付寶", "payme",
        "wechat pay", "wechatpay", "微信支付",
        "電子錢包", "錢包",
        // Round66：Tap&Go 拍住賞／BoC Pay／PayPal 貝寶／
        // 八達通銀包都係錢包戶口，增值提現轉帳同 AlipayHK
        // 一樣係轉賬，商戶付款照支出。八達通只認銀包／
        // 錢包複合詞，裸八達通車費唔入錢包表。
        "tap&go", "tap & go", "tap and go", "拍住賞",
        "boc pay", "bocpay", "paypal", "貝寶",
        "八達通銀包", "octopus wallet", "八達通錢包"
    ]

    private static let eWalletTopUpKeywords = [
        "alipayhk增值", "支付寶增值", "payme增值",
        "wechat pay增值", "微信支付增值", "電子錢包增值",
        "錢包增值", "alipayhk充值", "支付寶充值",
        "payme充值", "wechat pay充值", "微信支付充值",
        "電子錢包充值", "錢包充值", "增值至alipayhk",
        "增值至payme", "增值至wechat", "增值到alipayhk",
        "增值到payme", "錢包自動增值", "電子錢包自動增值",
        "wallet top-up", "wallet top up", "e-wallet top-up",
        // Round66：新錢包增值複合詞（捷徑 title／商戶名用）。
        "tap&go增值", "拍住賞增值", "boc pay增值", "paypal增值",
        "八達通銀包增值", "tap&go充值", "拍住賞充值",
        "boc pay充值", "paypal充值", "增值至tap&go",
        "增值至拍住賞", "增值至boc pay", "增值至paypal",
        "增值至八達通銀包"
    ]

    private static let eWalletWithdrawKeywords = [
        "電子錢包提現", "錢包提現", "alipayhk提現",
        "支付寶提現", "payme提現", "wechat pay提現",
        "微信支付提現", "提現至銀行", "提現到銀行",
        "提現至戶口", "提現到戶口", "錢包提款至銀行",
        "wallet withdrawal to bank",
        // Round66：新錢包提現＋AlipayHK 兌現（餘額兌現去
        // 銀行係提現轉賬，唔係收入；支票兌現唔入呢度，
        // 見 eWalletKind 支票守衛）。
        "tap&go提現", "拍住賞提現", "boc pay提現",
        "paypal提現", "paypal提款至銀行", "paypal withdrawal",
        "alipayhk兌現", "支付寶兌現", "兌現至銀行",
        "兌現到銀行", "兌現至戶口", "兌現到戶口"
    ]

    private static let eWalletFriendKeywords = [
        "轉帳俾朋友", "轉賬俾朋友", "轉帳給朋友",
        "轉賬給朋友", "轉俾朋友", "錢包轉帳", "錢包轉賬",
        "電子錢包轉帳", "電子錢包轉賬", "alipayhk轉帳",
        "alipayhk轉賬", "支付寶轉帳", "支付寶轉賬",
        "payme轉帳", "payme轉賬", "wechat pay轉帳",
        "wechat pay轉賬", "微信支付轉帳", "微信支付轉賬",
        // Round66：新錢包轉帳複合詞。
        "tap&go轉帳", "tap&go轉賬", "拍住賞轉帳", "拍住賞轉賬",
        "boc pay轉帳", "boc pay轉賬", "paypal轉帳", "paypal轉賬",
        "八達通銀包轉帳", "八達通銀包轉賬"
    ]

    private static let eWalletVoucherKeywords = [
        "政府電子消費券", "電子消費券", "消費券入賬",
        "消費券入帳", "消費券已存入", "消費券存入",
        "消費券派發", "消費券發放", "收到消費券",
        "consumption voucher credited",
        "consumption voucher"
    ]

    private static let eWalletIncomeOnlyKeywords = [
        "電子錢包回贈", "錢包回贈", "alipayhk回贈",
        "支付寶回贈", "payme回贈", "wechat pay回贈",
        "微信支付回贈", "回贈入錢包", "回贈存入錢包",
        "回贈已存入錢包", "積分入錢包", "積分存入錢包",
        "錢包積分入賬", "八達通回贈", "回贈存入八達通",
        // Round61 sweep：增值／充值／提現／轉帳回贈
        // 係錢包俾返嘅錢（收入），唔係增值本金轉賬；
        // 以前「AlipayHK增值回贈」俾增值表判轉賬。
        "增值回贈", "充值回贈", "提現回贈",
        "轉帳回贈", "轉賬回贈",
        "wallet cashback", "cashback to wallet",
        // Round66：新錢包回贈入錢包係收入。
        "tap&go回贈", "拍住賞回贈", "boc pay回贈",
        "paypal回贈", "八達通銀包回贈"
    ]

    private static let eWalletTransferKeywords =
        eWalletTopUpKeywords + eWalletWithdrawKeywords
        + eWalletFriendKeywords

    private static let eWalletIncomeKeywords =
        eWalletVoucherKeywords + eWalletIncomeOnlyKeywords
        + ["消費券"]

    private static let eWalletCategoryKeywords =
        eWalletTransferKeywords + eWalletIncomeKeywords

    /// Round60：電子錢包方向種類，全部歸「其他」
    /// （八達通增值除外，照舊交通）。
    private enum EWalletKind {
        case topUp, withdraw, friendTransfer
        case voucherIncome, walletIncome, fee
    }

    /// 判斷訊息係邊種電子錢包交易，唔係回 nil。次序
    /// 重要：消費券／回贈入錢包贏增值（派發入錢包係
    /// 收入唔係自己增值）、增值贏朋友轉帳。消費券付
    /// 款商戶消費、錢包收款、薪金租金捐款還款學費保
    /// 費轉帳、零售商戶付款排除，照各自規格。
    private static func eWalletKind(
        in lower: String, merchantLower: String = ""
    ) -> EWalletKind? {
        let retailMerchants = ["惠康", "百佳", "一田", "超市",
                               "街市", "便利店", "7-eleven",
                               "星巴克", "麥當勞", "大家樂",
                               "太興", "茶餐廳", "咖啡",
                               "港鐵", "九巴", "誠品",
                               "屈臣氏", "萬寧", "莎莎",
                               "ikea", "宜家", "淘寶",
                               "amazon", "豐澤", "hktvmall",
                               "崇光", "中電", "港燈"]
        // Round61 sweep：交通津貼／補貼增值入錢包係
        // 僱主／政府收入歸薪金（transportSalary 表），
        // 車費／乘車回贈入錢包跟返交通收入，唔俾錢包
        // 表搶做其他／轉賬。
        if containsAny(lower, transportSalaryKeywords)
            || containsAny(lower, ["車費回贈", "乘車回贈"]) {
            return nil
        }
        // Round61 sweep：增值／提現／轉帳手續費係俾
        // 出去嘅費用（支出其他），唔係增值本金轉賬；
        // 手續費回贈／退款照下面收入判斷。
        if containsAny(lower, ["手續費", "服務費"]),
           !containsAny(lower, ["回贈", "退款", "退回",
                                "refund"]),
           containsAny(lower, eWalletBrandKeywords
               + eWalletTransferKeywords
               + ["八達通增值", "自動增值", "消費券"]) {
            return .fee
        }
        if containsAny(lower, eWalletVoucherKeywords)
            || lower.contains("消費券") {
            // Round61 sweep：裸「以消費券付款／消費券
            // 支付」買嘢係商戶支出，唔係派發收入（以
            // 前只有付款成功先排除）；付款回贈入賬照
            // 收入。
            if containsAny(lower, ["付款成功", "已付款",
                                   "支付成功", "消費成功",
                                   "消費券付款", "消費券支付",
                                   "以消費券", "用消費券",
                                   "消費券消費"]),
               !containsAny(lower, ["入賬", "入帳", "存入",
                                    "派發", "發放", "收到",
                                    "回贈", "退款"]) {
                return nil
            }
            return .voucherIncome
        }
        if containsAny(lower, eWalletIncomeOnlyKeywords) {
            // Round61 sweep：明講已付款／已扣賬賺回贈
            // 嗰陣金額係俾出去嗰筆（增值本金／商戶消
            // 費），唔當回贈收入（跟銀行／信用卡一致）。
            let paidEarningCashback = lower.contains("回贈")
                && containsAny(lower, ["已付款", "付款成功",
                                       "已扣賬", "已扣款",
                                       "扣賬", "扣款"])
                && !containsAny(lower, ["已入賬", "已入帳",
                                        "退款", "退回",
                                        "credited"])
            if !paidEarningCashback {
                return .walletIncome
            }
        }
        if containsAny(lower, eWalletTopUpKeywords)
            || (containsAny(lower, eWalletBrandKeywords)
                && containsAny(lower, ["增值", "充值",
                                       "top-up", "top up"])) {
            return .topUp
        }
        // Round66：品牌＋提現／兌現有空格都認（「AlipayHK
        // 兌現成功」「Tap&Go 提現」複合詞配唔到）；支票兌現
        // 係支票入賬唔係錢包提現、積分／里數兌現係回贈
        // 收入，兩者都唔入提現。
        let brandCashOut = containsAny(lower, eWalletBrandKeywords)
            && containsAny(lower, ["提現", "兌現"])
            && !containsAny(lower, ["積分兌現", "里數兌現",
                                    "優惠券兌現", "禮券兌現"])
        if containsAny(lower, eWalletWithdrawKeywords) || brandCashOut {
            if containsAny(lower, ["支票", "cheque"]),
               !containsAny(lower, eWalletBrandKeywords) {
                return nil
            }
            if containsAny(lower, ["積分兌現", "里數兌現",
                                   "優惠券兌現", "禮券兌現"]),
               !containsAny(lower, ["提現", "兌現至銀行",
                                    "兌現到銀行"]) {
                return nil
            }
            if lower.contains("信用卡"),
               !containsAny(lower, eWalletBrandKeywords) {
                return nil
            }
            return .withdraw
        }
        if containsAny(lower, eWalletFriendKeywords) {
            if containsAny(lower, ["收到", "已收款",
                                   "收款成功", "received",
                                   "薪金", "工資", "出糧",
                                   "租金", "交租", "捐款",
                                   "月捐", "還款", "學費",
                                   "保費", "salary",
                                   // Round61 sweep：轉帳還
                                   // 信用卡係還款轉賬，唔係
                                   // 朋友轉帳。
                                   "還信用卡", "信用卡還款",
                                   "還卡數", "找卡數"]) {
                return nil
            }
            if containsAny(merchantLower, retailMerchants)
                || containsAny(lower, retailMerchants) {
                return nil
            }
            return .friendTransfer
        }
        return nil
    }

    /// Round60：電子錢包分類一律「其他」。
    private static func eWalletCategory(
        in lower: String, merchantLower: String = ""
    ) -> ExpenseCategory? {
        eWalletKind(in: lower, merchantLower: merchantLower) != nil
            ? .other : nil
    }

    /// Round60：由訊息推斷錢包戶口名，俾轉賬雙邊入賬。
    private static func eWalletAccountName(
        in lower: String
    ) -> String {
        if containsPayMeWord(lower) { return "PayMe" }
        if lower.contains("wechat") || lower.contains("微信") {
            return "WeChat Pay"
        }
        if lower.contains("alipay") || lower.contains("支付寶") {
            return "AlipayHK"
        }
        // Round66：Tap&Go／BoC Pay／PayPal 轉賬雙邊入返
        // 各自錢包戶口，唔好跌做泛稱電子錢包。
        if lower.contains("tap&go") || lower.contains("tap & go")
            || lower.contains("tap and go") || lower.contains("拍住賞") {
            return "Tap&Go"
        }
        if lower.contains("boc pay") || lower.contains("bocpay") {
            return "BoC Pay"
        }
        if lower.contains("paypal") || lower.contains("貝寶") {
            return "PayPal"
        }
        if lower.contains("八達通") || lower.contains("octopus") {
            return "八達通"
        }
        return "電子錢包"
    }

    /// Round15：薪金／僱主俾嘅收入用詞。以前得「薪金／出糧／salary」，
    /// 月薪／工資／PAYROLL／花紅／雙糧／佣金／津貼入賬全部跌做「其他」，
    /// 淨係寫「出糧 HKD …」冇入賬字眼仲會變轉賬＋待確認；捷徑金額
    /// fallback 嗰陣 title 係「月薪／花紅」更會當支出。分類／方向／
    /// 收入判斷／金額計分共用同一張表，唔好四邊唔一致。
    /// 英文 commission 唔入表：銀行月結單 COMMISSION CHARGE 係手續費支出。
    // Round33 compile-time：closure-append 形式（語意同原本
    // `a + b + c` 串連完全一樣，元素／次序不變），避免長串連
    // 表令 type checker solver timeout。加新表請加多行 append。
    private static let salaryKeywords: [String] = {
        var v: [String] = [
            "薪金", "出糧", "月薪", "工資", "工资", "薪酬", "底薪", "基本薪金",
            "花紅", "雙糧", "年終獎金", "獎金", "佣金", "津貼", "加班費",
            "遣散費", "長期服務金", "代通知金",
            // Round19：長者福利金係政府收入，同津貼一樣歸薪金分類
            // （「長者生活津貼／照顧者津貼」靠「津貼」已中，呢度補
            // 簡稱生果金／長生津同綜援，以前入賬跌做其他／轉賬）。
            "生果金", "長生津", "綜援",
            // Round20：獎學金／助學金／學生資助係收入，同津貼一樣
            // 歸薪金分類（「書簿津貼／車船津貼」靠「津貼」已中，
            // 呢度補冇津貼字眼嘅獎學金／助學金／學生資助，以前
            // 入賬跌做其他）。唔加裸「學生」：學生八達通係交通、
            // 學生宿舍係教育，唔可以一刀切當收入。
            "獎學金", "助學金", "學生資助", "學生財務資助",
            "scholarship", "bursary", "student financial assistance",
            "payroll", "salary", "bonus", "allowance", "wages",
            "net pay", "gross pay"
        ]
        v += freelancerIncomeKeywords
        // Round32：副業收入同兼職收入一樣歸薪金，分類／
        // 方向／收入判斷／金額計分共用。
        v += sideHustleIncomeKeywords
        // Round37：學生津貼／持續進修基金資助同獎學金
        // 一樣歸薪金，分類／方向／收入判斷共用。
        v += schoolAllowanceKeywords
        // Round38：殮葬費津貼／恩恤金撫恤金同津貼一樣
        // 歸薪金，分類／方向／收入判斷共用。
        v += funeralAllowanceKeywords
        v += funeralSalaryKeywords
        // Round39：律師薪金／法律顧問收入同薪金一樣歸
        // 薪金，分類／方向／收入判斷共用。
        v += legalSalaryKeywords
        // Round40：保險代理佣金／保險公司薪金同薪金一
        // 樣歸薪金，分類／方向／收入判斷共用。
        v += insuranceSalaryKeywords
        // Round41：健身教練收入／健身津貼同薪金一樣歸
        // 薪金，分類／方向／收入判斷共用。
        v += fitnessSalaryKeywords
        // Round42：興趣導師收入／興趣津貼同薪金一樣歸
        // 薪金，分類／方向／收入判斷共用。
        v += hobbySalaryKeywords
        // Round43：廚師侍應收入／餐飲膳食津貼同薪金一
        // 樣歸薪金，分類／方向／收入判斷／金額計分共
        // 用。
        v += diningSalaryKeywords
        // Round44：超市街市檔主收入／買餸津貼同薪金一
        // 樣歸薪金，分類／方向／收入判斷／金額計分共
        // 用。
        v += grocerySalaryKeywords
        // Round45：交通補貼／車船津貼／司機收入同薪金
        // 一樣歸薪金，分類／方向／收入判斷／金額計分共
        // 用。
        v += transportSalaryKeywords
        // Round46：電費補貼／電費紓緩／員工薪金同薪金
        // 一樣歸薪金，分類／方向／收入判斷／金額計分
        // 共用。
        v += utilitiesSalaryKeywords
        // Round47：購物津貼／售貨員薪金同薪金一樣歸薪
        // 金，分類／方向／收入判斷／金額計分共用。
        v += shoppingSalaryKeywords
        // Round48：娛樂津貼／售票員薪金同薪金一樣
        // 歸薪金，分類／方向／收入判斷／金額計分共
        // 用。
        v += entertainmentSalaryKeywords
        // Round49：美容津貼／美容師薪金同薪金一樣
        // 歸薪金，分類／方向／收入判斷／金額計分共
        // 用。
        v += beautySalaryKeywords
        // Round50：醫療津貼／醫生護士薪金同薪金一
        // 樣歸薪金，分類／方向／收入判斷／金額計分
        // 共用。
        v += medicalSalaryKeywords
        // Round51：寵物津貼／獸醫薪金同薪金一樣歸
        // 薪金，分類／方向／收入判斷／金額計分共
        // 用。
        v += petSalaryKeywords
        // Round52：社交津貼／開工利是／活動統籌薪
        // 金同薪金一樣歸薪金，分類／方向／收入判斷
        // ／金額計分共用。
        v += socialSalaryKeywords
        // Round53：教育培訓津貼／講師收入同薪金一
        // 樣歸薪金，分類／方向／收入判斷／金額計分
        // 共用。
        v += educationSalaryKeywords
        // Round54：旅遊出差津貼／導遊領隊收入同薪
        // 金一樣歸薪金，分類／方向／收入判斷／金
        // 額計分共用。
        v += travelSalaryKeywords
        // Round55：訂閱津貼／平台工資同薪金一樣歸
        // 薪金，分類／方向／收入判斷／金額計分共
        // 用。Round55 sweep：旅行工資佣金獎金經
        // travelSalaryKeywords 入。
        v += subscriptionSalaryKeywords
        // Round56：租金津貼／地產代理工資同薪金一樣
        // 歸薪金，分類／方向／收入判斷／金額計分共
        // 用。
        v += rentSalaryKeywords
        // Round57：日薪時薪三糧勤工獎職津離職補償
        // OT費同英文 overtime/severance 同薪金一樣
        // 歸薪金，分類／方向／收入判斷／金額計分共
        // 用。
        v += salaryIncomeKeywords
        return v
    }()

    /// 方向關鍵字（金額附近用）：中文加英文對應字，英文訊息例如 "charged USD 19.99" 都判斷到。
    // Round33 compile-time：closure-append 形式（語意同原本
    // `a + b + c` 串連完全一樣，元素／次序不變），避免長串連
    // 表令 type checker solver timeout。加新表請加多行 append。
    private static let incomeDirectionKeywords: [String] = {
        var v: [String] = [
            "存入", "入賬", "入帳", "收到", "退款", "退回", "退稅", "收款", "轉入",
            "到賬", "到帳", "到账", "tax refund",
            // PayMe／轉數快收款寫法：「陳大文已向你付款」「俾咗你」係收入，
            // 唔係支出（「付款」嗰個出現位置會喺 nearestDirectionDistance 跳過）。
            "向你付款", "俾咗你", "畀咗你", "俾你", "畀你",
            "credited", "received", "refund", "deposited",
            // Parser round9：英文收款標籤係收入方向
            // （Payer:／Remitter:／Received from …）。
            "received from", "payer:", "payer：",
            "remitter:", "remitter：",
            // Round66：沖正／交易撤銷／拒付入賬／部分退款係
            // 錢返嚟嘅收入方向（作廢／凍結解除入口已忽略、
            // 拒付撤銷重新扣賬 parse 覆寫做支出）。
            "沖正", "交易撤銷", "撤銷交易", "拒付成功", "拒付入賬",
            "拒付已入賬", "部分退款", "chargeback credited",
            "chargeback won", "reversal credited",
            "transaction reversed", "partial refund"
        ]
        v += salaryKeywords
        v += rentalIncomeKeywords
        v += mortgageCashbackKeywords
        v += investmentIncomeKeywords
        v += weddingIncomeKeywords
        v += babyIncomeKeywords
        v += renovationIncomeKeywords
        // Round28：退休金／長俸／年金派發／安老按揭月入係
        // 收入方向（供款保費複合詞喺支出表，距離決勝後
        // parse 退休覆寫定方向）。
        v += retirementIncomeKeywords
        v += retirementOtherIncomeKeywords
        // Round29：緊急援助金／基金利息係收入方向（存入
        // 提取唔入呢度，parse 緊急基金覆寫定做轉賬）。
        v += emergencyAidKeywords
        v += emergencyFundInterestKeywords
        // Round30：朋友還錢／還款回贈係收入方向（還卡數
        // 轉賬、貸款供款支出唔入呢度，parse 債務覆寫
        // 定方向）。
        v += debtIncomeKeywords
        // Round31：收到捐款／籌款收入係收入方向（捐款支出
        // 唔入呢度，parse 慈善覆寫定方向）。
        v += charityIncomeKeywords
        // Round32：副業收入係收入方向（入貨檔租喺支出表，
        // 距離決勝後 parse 副業覆寫定方向）。
        v += sideHustleIncomeKeywords
        // Round33：按金退回係收入方向（搬屋開支喺支出表，
        // 距離決勝後 parse 搬屋覆寫定方向）。
        v += movingIncomeKeywords
        // Round34：簽證費退款係收入方向（移民開支喺支出
        // 表，距離決勝後 parse 移民覆寫定方向）。
        v += immigrationIncomeKeywords
        // Round35：院舍按金退回係收入方向（護老開支喺
        // 支出表，距離決勝後 parse 護老覆寫定方向）。
        v += elderlyCareIncomeKeywords
        // Round36：外傭中介費退款係收入方向（外傭月薪喺
        // 支出表，距離決勝後 parse 外傭覆寫定方向）。
        v += domesticHelperIncomeKeywords
        // Round37：學校債券退款／學生津貼係收入方向
        // （學校雜費喺支出表，距離決勝後 parse 學校
        // 覆寫定方向）。
        v += schoolRefundKeywords
        v += schoolAllowanceKeywords
        // Round38：收到帛金／殯儀費退款／殮葬費津貼係
        // 收入方向（殯儀費喺支出表，距離決勝後 parse
        // 喪禮覆寫定方向）。
        v += funeralIncomeKeywords
        v += funeralAllowanceKeywords
        // Round39：賠償金／和解金／律師費退款係收入方
        // 向（律師費喺支出表，距離決勝後 parse 法律覆
        // 寫定方向）。
        v += legalIncomeKeywords
        // Round40：保險賠償／理賠／保費退款係收入方向
        // （保費喺支出表，距離決勝後 parse 保險覆寫定
        // 方向）。
        v += insuranceIncomeKeywords
        // Round41：健身會籍／堂費退款係收入方向（月費喺
        // 支出表，距離決勝後 parse 健身覆寫定方向）。
        v += fitnessIncomeKeywords
        // Round42：工作坊／門票退款係收入方向（堂費喺
        // 支出表，距離決勝後 parse 興趣覆寫定方向）。
        v += hobbyIncomeKeywords
        // Round43：餐飲／外賣退款係收入方向（餐費喺支
        // 出表，距離決勝後 parse 餐飲覆寫定方向）。
        v += diningIncomeKeywords
        // Round44：超市／買餸退款係收入方向（買餸喺支
        // 出表，距離決勝後 parse 買餸覆寫定方向）。
        v += groceryIncomeKeywords
        // Round45：車費／月票退款係收入方向（車費喺支
        // 出表，距離決勝後 parse 交通覆寫定方向）。
        v += transportIncomeKeywords
        // Round46：電費／寬頻退款係收入方向（電費喺支
        // 出表，距離決勝後 parse 水電覆寫定方向）。
        v += utilitiesIncomeKeywords
        // Round47：購物／退貨退款係收入方向（購物喺支
        // 出表，距離決勝後 parse 購物覆寫定方向）。
        v += shoppingIncomeKeywords
        // Round48：戲院／演唱會退款中獎派彩係收入
        // 方向（門票喺支出表，距離決勝後 parse 娛
        // 樂覆寫定方向）。
        v += entertainmentIncomeKeywords
        // Round49：美容／剪髮退款回贈係收入方向
        // （剪髮喺支出表，距離決勝後 parse 美容覆
        // 寫定方向）。
        v += beautyIncomeKeywords
        // Round50：醫療／診金退款回贈係收入方向
        // （診金喺支出表，距離決勝後 parse 醫療覆
        // 寫定方向）。
        v += medicalIncomeKeywords
        // Round51：寵物／貓糧退款回贈係收入方向
        // （貓糧喺支出表，距離決勝後 parse 寵物覆
        // 寫定方向）。
        v += petIncomeKeywords
        // Round52：收利是／聚會退款係收入方向（利
        // 是喺支出表，距離決勝後 parse 社交覆寫定方
        // 向）。
        v += socialIncomeKeywords
        // Round53：課程培訓退款係收入方向（課程費
        // 喺支出表，距離決勝後 parse 教育覆寫定方
        // 向）。
        v += educationIncomeKeywords
        // Round54：機票酒店旅行團退款係收入方向
        // （機票酒店喺支出表，距離決勝後 parse 旅
        // 行覆寫定方向）。
        v += travelIncomeKeywords
        // Round55：訂閱退款係收入方向（訂閱費喺支
        // 出表，距離決勝後 parse 訂閱覆寫定方向）。
        v += subscriptionIncomeKeywords
        // Round56：租金退款／收租係收入方向（租金喺
        // 支出表，距離決勝後 parse 租金覆寫定方向）。
        v += rentIncomeKeywords
        // Round58：現金回贈年費退回係收入字眼（簽帳年費唔入呢度，looksLikeIncome 信用卡守衛先判）。
        v += creditCardIncomeKeywords
        // Round59：入票利息銀行回贈係收入字眼（收費FPS唔入呢度，looksLikeIncome 銀行守衛先判）。
        v += bankFeesIncomeKeywords
        // Round60：消費券派發回贈入錢包係收入字眼（增值提現唔入呢度，looksLikeIncome 錢包守衛先判）。
        v += eWalletIncomeKeywords
        return v
    }()

    // Round33 compile-time：closure-append 形式（語意同原本
    // `a + b + c` 串連完全一樣，元素／次序不變），避免長串連
    // 表令 type checker solver timeout。加新表請加多行 append。
    private static let expenseDirectionKeywords: [String] = {
        var v: [String] = [
            // Overnight round30：「繳納」係內地稅費／公用事業
            // 常用詞（简体已缴纳成功正規化做已繳納成功），以前
            // 成個 parser 冇呢個詞，方向跌做轉賬待確認。
            "簽賬", "消費", "付款", "扣賬", "轉出", "提款", "繳費", "繳付", "繳稅", "繳納", "開出支票",
            // Overnight round41：「已從信用卡扣除／購買成功／
            // 已成功收取／App 內購買」以前冇支出方向詞，商戶
            // 又唔喺分類表（選位費／貴賓室通行證／里數稅費／
            // 首月月費）嗰陣跌做轉賬＋待確認。還款已扣除由
            // 還款覆寫照做轉賬，唔受影響。
            "已扣除", "扣除", "購買成功", "已購買", "內購買",
            "成功收取", "已成功收取",
            "charged", "purchase", "spent", "debited", "paid", "payment", "withdrawal",
            "approved", "authorised", "authorized", "車費", "支付成功", "txn of", "transaction of",
            // Parser round9：英文付款標籤係支出方向
            // （Payee:／Beneficiary:／Sent to …）；FPS
            // 轉賬俾人上面 bankFees 覆寫返轉賬。
            "sent to", "payee:", "payee：",
            "beneficiary:", "beneficiary：", "biller:",
            "biller："
            // Round24：投資費用係支出方向（證券佣金唔俾「佣金」薪金
            // 收入詞搶走；打和嗰陣 parse 投資覆寫會定方向）。
        ]
        v += investmentFeeKeywords
        // Round28：退休供款保費／歡送宴係支出方向（提取
        // 整合唔入呢度，parse 退休覆寫定做轉賬）。
        v += retirementExpenseKeywords
        v += retirementSocialKeywords
        // Round29：捐款俾緊急基金係支出方向（存入提取
        // 唔入呢度，parse 緊急基金覆寫定做轉賬）。
        v += emergencyDonationKeywords
        // Round30：貸款供款／財務費用係支出方向（還卡數
        // 唔入呢度，parse 債務覆寫定做轉賬）。
        v += debtLoanRepaymentKeywords
        v += debtFeeKeywords
        // Round31：捐款／月捐／助養係支出方向（收到捐款
        // 複合詞喺收入表，距離決勝後 parse 慈善覆寫定方向）。
        v += charityExpenseKeywords
        // Round32：入貨／檔租係支出方向。
        v += sideHustleExpenseKeywords
        // Round33：搬屋費／倉租／租金按金係支出方向。
        v += movingExpenseKeywords
        // Round34：簽證費／移民顧問費係支出方向。
        v += immigrationExpenseKeywords
        // Round35：院舍月費／社區照顧券自付額係支出方向。
        v += elderlyCareExpenseKeywords
        // Round36：外傭月薪／膳食津貼係支出方向（唔俾
        // 「月薪／津貼」薪金收入詞搶走）。
        v += domesticHelperExpenseKeywords
        // Round37：學校雜費／學校債券係支出方向（唔俾
        // 「債券」投資、「津貼」薪金收入詞搶走）。
        v += schoolExpenseKeywords
        // Round38：殯儀費／龕位費／帛金係支出方向（唔
        // 俾「津貼」薪金收入詞搶走）。
        v += funeralExpenseKeywords
        // Round39：律師費／訴訟費／法庭罰款係支出方向
        // （唔俾「顧問費」薪金收入詞搶走）。
        v += legalExpenseKeywords
        // Round40：保費／續保／壽險醫保係支出方向（唔
        // 俾「津貼／佣金」薪金收入詞搶走）。
        v += insuranceExpenseKeywords
        // Round41：健身月費／瑜伽堂／場地租用係支出方向
        // （唔俾「津貼／佣金」薪金收入詞搶走）。
        v += fitnessExpenseKeywords
        // Round42：工作坊費／興趣堂／營地門票係支出方
        // 向（唔俾「津貼／佣金」薪金收入詞搶走）。
        v += hobbyExpenseKeywords
        // Round43：餐費／茶餐廳／外賣係支出方向（唔俾
        // 「津貼」薪金收入詞搶走）。
        v += diningExpenseAllKeywords
        // Round44：買餸／超市街市係支出方向（唔俾
        // 「津貼」薪金收入詞搶走）。
        v += groceryExpenseAllKeywords
        // Round45：車費／港鐵巴士月票係支出方向（唔俾
        // 「津貼／補貼」薪金收入詞搶走）。
        v += transportExpenseAllKeywords
        // Round46：電費／中電港燈寬頻電話係支出方向
        // （唔俾補貼薪金收入詞搶走）。
        v += utilitiesExpenseAllKeywords
        // Round47：購物／崇光京東網購買衫係支出方向
        // （唔俾津貼薪金收入詞搶走）。
        v += shoppingExpenseAllKeywords
        // Round48：戲飛／演唱會門票主題公園課金係
        // 支出方向（唔俾津貼薪金收入詞搶走）。
        v += entertainmentExpenseAllKeywords
        // Round49：剪髮／facial／美甲脫毛係支出方
        // 向（唔俾津貼薪金收入詞搶走）。
        v += beautyExpenseAllKeywords
        // Round50：睇醫生／診金／藥費／牙醫係支出
        // 方向（唔俾津貼薪金收入詞搶走）。
        v += medicalExpenseAllKeywords
        // Round51：寵物開支／毛孩／貓糧／獸醫係支
        // 出方向（唔俾津貼薪金收入詞搶走）。
        v += petExpenseAllKeywords
        // Round52：利是／聚會／派對／送禮係支出方
        // 向（唔俾津貼薪金收入詞搶走）。
        v += socialExpenseAllKeywords
        // Round53：教育開支／網課／培訓費係支出方
        // 向（唔俾津貼薪金收入詞搶走）。
        v += educationExpenseAllKeywords
        // Round54：旅行開支／機票／酒店係支出方向
        // （唔俾津貼薪金收入詞搶走）。
        v += travelExpenseAllKeywords
        // Round55：訂閱費／Netflix／iCloud 係支出
        // 方向（唔俾津貼薪金收入詞搶走）。
        v += subscriptionExpenseAllKeywords
        // Round56：租金／交租／公屋租金係支出方向
        // （唔俾津貼薪金收入詞搶走）。
        v += rentExpenseAllKeywords
        // Round58：簽帳碌卡年費財務費用預借現金都係交易字眼（方向之後覆寫）。
        v += creditCardExpenseKeywords
        // Round59：銀行收費FPS轉帳都係交易字眼（方向之後覆寫）。
        v += bankFeesExpenseKeywords
        // Round60：錢包增值提現朋友轉帳都係交易字眼（方向之後覆寫做轉賬）。
        v += eWalletTransferKeywords
        return v
    }()

    /// 用離最佳金額最近嘅方向詞決定方向。
    /// - 最近兩個方向詞距離相差少過 10 個字符，或者 80 個字符內完全冇方向詞：
    ///   方向 .transfer ＋ ambiguous（標待確認）。
    /// - 冇金額位置嗰陣沿用計數法，但打和／零命中都改做 .transfer ＋ ambiguous。
    /// - incomeDistance／expenseDistance 係最近方向詞嘅原始距離（唔截
    ///   80 字上限，搵唔到回 nil），俾 parse 尾段守衛分辨「遠處有收入
    ///   詞」同「成句冇收入詞、靠簡寫種類判收入」。
    private static func detectDirection(lower: String, amountRange: NSRange?)
        -> (direction: TransactionDirection, ambiguous: Bool,
            incomeDistance: Int?, expenseDistance: Int?) {
        if let amountRange = amountRange {
            let nsLower = lower as NSString
            let incomeDistance = nearestDirectionDistance(keywords: incomeDirectionKeywords, amountRange: amountRange, in: nsLower)
            let expenseDistance = nearestDirectionDistance(keywords: expenseDirectionKeywords, amountRange: amountRange, in: nsLower)
            let incomeNear = incomeDistance.flatMap { $0 <= 80 ? $0 : nil }
            let expenseNear = expenseDistance.flatMap { $0 <= 80 ? $0 : nil }
            if incomeNear == nil && expenseNear == nil {
                return (.transfer, true, incomeDistance, expenseDistance)
            }
            if let income = incomeNear, let expense = expenseNear {
                if abs(income - expense) < 10 {
                    return (.transfer, true, incomeDistance, expenseDistance)
                }
                return (income < expense ? .income : .expense, false,
                        incomeDistance, expenseDistance)
            }
            if incomeNear != nil {
                return (.income, false, incomeDistance, expenseDistance)
            }
            return (.expense, false, incomeDistance, expenseDistance)
        }
        let incomeHits = incomeKeywords.filter { lower.contains($0) }.count
        let expenseHits = expenseKeywords.filter { lower.contains($0) }.count
        if incomeHits > expenseHits {
            return (.income, false, nil, nil)
        }
        if expenseHits > incomeHits {
            return (.expense, false, nil, nil)
        }
        // 冇關鍵字或者打和：方向唔肯定，改做轉賬＋待確認，唔再預設支出。
        return (.transfer, true, nil, nil)
    }

    /// 搵一組方向關鍵字入面離金額最近嗰個出現位置嘅距離（字符數），搵唔到回 nil。
    private static func nearestDirectionDistance(keywords: [String], amountRange: NSRange, in nsLower: NSString) -> Int? {
        var nearest: Int? = nil
        for keyword in keywords {
            var searchRange = NSRange(location: 0, length: nsLower.length)
            while searchRange.location < nsLower.length {
                let found = nsLower.range(of: keyword, options: [], range: searchRange)
                if found.location == NSNotFound {
                    break
                }
                // 「付款人：」／「收款人：」係標籤，唔係方向證據：
                // 轉數快收款訊息寫住付款人，唔可以因為「付款」兩個字變支出；
                // 已付款訊息寫住收款人，亦唔可以變收入。
                // 「向你付款」入面嘅「付款」同理，成句係收入。
                let nextLocationForSkip = found.location + found.length
                let followedByPerson = nextLocationForSkip < nsLower.length
                    && nsLower.substring(with: NSRange(location: nextLocationForSkip, length: 1)) == "人"
                let precededByToYou = keyword == "付款" && found.location >= 2
                    && nsLower.substring(with: NSRange(location: found.location - 2, length: 2)) == "向你"
                if !((keyword == "付款" || keyword == "收款") && followedByPerson) && !precededByToYou {
                    let distance = gapBetween(found, amountRange)
                    if nearest == nil || distance < nearest! {
                        nearest = distance
                    }
                }
                let nextLocation = found.location + max(found.length, 1)
                if nextLocation >= nsLower.length {
                    break
                }
                searchRange = NSRange(location: nextLocation, length: nsLower.length - nextLocation)
            }
        }
        return nearest
    }

    /// 兩個 NSRange 之間嘅字符距離；重疊嗰陣係 0。
    private static func gapBetween(_ first: NSRange, _ second: NSRange) -> Int {
        if NSIntersectionRange(first, second).length > 0 {
            return 0
        }
        if first.location + first.length <= second.location {
            return second.location - (first.location + first.length)
        }
        return first.location - (second.location + second.length)
    }

    // MARK: - OTP / footer

    /// 刪走 footer 行／footer 部分：行入面由 footer 字眼開始嘅部分成段刪走，
    /// 前面嘅交易內容保留（例如同一行「簽賬 HKD 100。切勿向任何人透露。」）。
    private static func strippingFooter(_ message: String) -> String {
        let lines = message.components(separatedBy: .newlines)
        var cleanedLines: [String] = []
        for line in lines {
            var kept = line
            var earliest: Range<String.Index>? = nil
            for phrase in footerPhrases {
                if let range = line.range(of: phrase, options: .caseInsensitive) {
                    if earliest == nil || range.lowerBound < earliest!.lowerBound {
                        earliest = range
                    }
                }
            }
            if let cut = earliest {
                kept = String(line[..<cut.lowerBound])
            }
            cleanedLines.append(kept)
        }
        return cleanedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 係咪有獨立數字碼（OTP）。Overnight round3：除咗一段連續
    /// 4-9 位（9 位碼以前漏咗），空格／連字號分組嘅碼都計
    /// （「1 2 3 4 5 6」「123-456」「123 456」總位數 4-9）——
    /// 以前分組碼每組得 1-3 位，OTP 守衛俾繞過，授權訊息當
    /// 已付款入帳。日期形（2026-12-15／15-12-2026）唔計，
    /// 唔好因為訊息有到期日就誤判有碼；10 位以上（電話／
    /// 戶口號碼）唔計。Caller 仲要 OTP 字眼＋（冇交易字眼
    /// 或者授權字眼兼冇完成字眼）先忽略，呢度唔會單獨吞交易。
    private static func containsStandaloneCode(_ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(
            pattern: "[0-9]+(?:[ -][0-9]+)*", options: [])
        else { return false }
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)
        for match in regex.matches(in: text, range: range) {
            let groups = nsText.substring(with: match.range)
                .components(separatedBy: CharacterSet(charactersIn: " -"))
            let totalDigits = groups.reduce(0) { $0 + $1.count }
            guard totalDigits >= 4 && totalDigits <= 9 else { continue }
            if groups.count == 3,
               groups[0].count == 4 || groups[2].count == 4 {
                continue // 日期形，唔係碼
            }
            return true
        }
        return false
    }

    // MARK: - 商戶

    private static func extractMerchant(from message: String) -> String? {
        let nsMessage = message as NSString
        let patterns = [
            // GH327：標籤＋無空格商戶名＋標點／行尾，
            // 直接成個名抽出嚟，唔好俾後面明細子句
            // （「商戶：金華茶餐廳，每日上限 HK$10,000」）
            // 令標籤抽取失敗、跌落 knownMerchants 後備
            // 抽剩泛稱「茶餐廳」。名入面有空格（Apple
            // Store／SQ *Blue Bottle）呢條唔中，跌落
            // 下面複雜標籤 pattern 照舊處理；抽到泛稱
            // （商戶：月薪）cleanMerchant 回 nil，繼續
            // 試之後嘅標籤／pattern，唔會搶走真僱主名。
            #"(?:商戶全稱|商戶名稱|收款機構|繳費機構|付款機構|收款方|收款人|付款對象|付款人|僱主|商戶|merchant|payee|payer|beneficiary|remitter|biller)\s*[:：]\s*([^\s\n,，。;；:：\(（]{2,40})(?=[,，。;；\n\(（]|$)"#,
            #"(?:商戶全稱|商戶名稱|收款機構|繳費機構|付款機構|收款方|付款對象|付款人|僱主|商戶|merchant|payee|payer|beneficiary|remitter|biller)\s*[:：]\s*([^\n,，。;；]+?)(?:\s+(?:已退款|已|簽賬|消費|付款|退款|HKD|HK\$|\$|amount|金額|[0-9])|\s*[\(（]|[,，。;；\n]|$)"#,
            // Parser round9：英文動詞標籤冇冒號都認
            // （Received from Mary／Sent to Peter）；
            // 中文標籤照舊要冒號，唔好將「商戶付款」
            // 抽做商戶名。
            #"(?:received\s+from|sent\s+to|paid\s+to)\s*[:：]?\s*([^\n,，。;；]+?)(?:\s+(?:已退款|已|簽賬|消費|付款|退款|HKD|HK\$|\$|amount|金額|[0-9])|\s*[\(（]|[,，。;；\n]|$)"#,
            #"(?:商戶名稱|商戶|merchant)\s+([^\n,，。;；]+?)(?:\s+(?:已退款|已|簽賬|消費|付款|退款|HKD|HK\$|\$)|[，。;；\n]|$)"#,
            #"(?:\bat\b|@)\s*([A-Za-z0-9][A-Za-z0-9 .&'*\-]{1,40}?)(?:\s+on\s|\s+for\s|[.,;]|$)"#,
            #"(?:paid|payment)\s+(?:HKD|HK\$|\$)\s*[0-9,.]+\s+to\s+([^\n,，。;；]{2,40}?)(?:[，。;；\n]|$)"#,
            // Parser round9：銀行 descriptor 前綴
            // （SQ *／PAYPAL *／GOOGLE *／POS／EC／
            // INTL）後面先係真商戶名，抽嗰陣剝走前綴，
            // 商戶學習唔好學到「SQ *BLUE BOTTLE」。
            #"(?:(?<![A-Za-z])(?:SQ|PAYPAL|GOOGLE)\s*\*|(?<![A-Za-z])(?:POS|EC|INTL)(?:\s+|/|\*))\s*([A-Za-z0-9][A-Za-z0-9 .&'*\-]{1,40}?)(?:\s+(?:HKD|HK\$|\$|USD|CNY|JPY|debited|credited|payment|paid|on|for)\b|\s+[0-9]|[.,;，。;；]|$)"#,
            // Parser round9：PPS／EPS／ATM 繳費格式
            // 「PPS繳費成功：中電 HKD…」／「ATM bill
            // payment: HK Electric HKD…」／「繳費予中電」。
            #"(?:繳費靈|易辦事|櫃員機|(?<![A-Za-z])(?:PPS|EPS|ATM)(?![A-Za-z]))\s*(?:繳費成功|繳付成功|繳費|繳付|付款成功|付款|支付|bill\s+payment|payment)?\s*[:：]\s*([^\n,，。;；]{2,40}?)(?:\s+(?:HKD|HK\$|\$|[0-9])|[,，。;；\n]|$)"#,
            #"(?:繳費予|繳付予|繳費俾|bill\s+payment\s+to|payment\s+to)\s*([^\n,，。;；]{2,40}?)(?:\s+(?:HKD|HK\$|\$|[0-9])|[,，。;；\n]|$)"#,
            // 「請於／須於／將於／應於／定於…」係期限／未來時間，唔係
            // 「於<商戶>」地點：唔擋住嘅話「管理費已繳付，請於下月
            // 到期日前繳付下期」會抽咗「下月到期日前繳付下期」做商戶，
            // 仲因為有商戶名而唔使待確認。lookbehind 擋走呢啲前綴，
            // 真商戶寫法（閣下於百佳／你喺百佳／位於…）唔受影響。
            // Round66 Mox regression：英文多詞商戶夾喺「在…消費」
            // 中間（在 Hutchison Telecom 消費），空格唔可以截斷
            // 商戶名，唔係抽唔到商戶俾 CashBack 搶做收入。
            #"(?<![請須將應定])(?:於|在|喺)\s*([A-Za-z][A-Za-z0-9 .&'*\-]{1,40}?)(?:簽賬|消費|付款|購物|扣賬|扣款|交易)"#,
            #"(?<![請須將應定])(?:於|在|喺)\s*([^\s,，。;；:：]{2,30}?)(?:簽賬|消費|付款|購物|扣賬|扣款|交易)"#,
            #"(?<![請須將應定])(?:於|在|喺)\s*([^\s,，。;；:：]{2,30}?)(?:\s+(?:HKD|HK\$|\$|CNY|RMB|JPY|KRW|THB|USD|韓元|泰銖)|[，。;；]|$)"#,
            #"(?:付款予|轉賬予|轉帳予|付款俾|轉賬俾|收款人|向)\s*[:：]?\s*([^\s,，。;；]{2,30}?)\s*(?:付款|支付|轉賬|轉帳|HKD|HK\$|\$|,|，|。|$)"#,
            #"(?:交易|車費)\s*[:：]\s*([^\s,，。;；]{2,30}?)(?:\s|車費|扣賬|HK\$|HKD|$)"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let fullRange = NSRange(location: 0, length: nsMessage.length)
            for match in regex.matches(in: message, range: fullRange) {
                guard match.numberOfRanges > 1 else { continue }
                let raw = nsMessage.substring(with: match.range(at: 1))
                if let cleaned = cleanMerchant(raw) {
                    return cleaned
                }
            }
        }
        // Apple Wallet 通知格式：第一行「銀包/Wallet/Apple Pay」，
        // 第二行商戶名，之後金額＋卡。商戶名喺標題，冇方向詞。
        let lines = message.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if lines.count >= 3 {
            let head = normalizedWalletHead(lines[0])
            if head == "銀包" || head == "wallet" || head == "apple pay" || head == "apple 銀包" {
                if let cleaned = cleanMerchant(lines[1]) {
                    return cleaned
                }
            }
        }
        // GH325：泛稱收入／退款字眼唔係商戶名——「薪金／
        // 花紅／現金回贈／積分兌換現金回贈 HKD … 已入賬」
        // 冇僱主／商戶名嗰陣要跌做未知商戶＋待確認，唔好
        // 因為 knownMerchants 有呢啲簡寫就當有商戶唔使核對；
        // 「部分退款 HKD 30，商戶：百佳」亦唔好俾最早出現
        // 嘅「部分退款」搶走真商戶。分類／方向照跟全文
        // 關鍵字，唔受影響。
        // 後備：訊息入面出現已知商戶名。按訊息入面最早出現位置揀，
        // 唔係按 list 順序（例如訊息同時有「八達通」同「麥當勞」，唔會永遠揀錯）；
        // 同一位置揀較長嗰個（「壽司郎」贏「壽司」、「寵物店」贏「寵物」）。
        let lower = message.lowercased()
        let nsLower = lower as NSString
        var bestKnown: String? = nil
        var bestLocation = Int.max
        for known in knownMerchants
        where !genericMerchantPhrases.contains(known) {
            var range = nsLower.range(of: known.lowercased())
            // GH336：「生果金」係長者福利金（薪金收入），
            // 唔係買生果——以前 knownMerchants 裸「生果」
            // 子字串中咗「生果金」頭兩個字，抽到商戶
            // 「生果」，Round19 規格要跌未知商戶＋待確認。
            // 生果後面緊貼「金」嗰個出現唔算，繼續搵下
            // 一個獨立「生果」（買餸簡寫照抽）。
            while known == "生果", range.location != NSNotFound {
                let after = range.location + range.length
                guard after < nsLower.length,
                      nsLower.substring(
                        with: NSRange(location: after, length: 1)) == "金"
                else { break }
                let nextStart = after
                guard nextStart < nsLower.length else {
                    range = NSRange(location: NSNotFound, length: 0)
                    break
                }
                range = nsLower.range(
                    of: known.lowercased(),
                    range: NSRange(
                        location: nextStart,
                        length: nsLower.length - nextStart))
            }
            if range.location != NSNotFound
                && (range.location < bestLocation
                    || (range.location == bestLocation
                        && known.count > (bestKnown?.count ?? 0))) {
                bestLocation = range.location
                bestKnown = known
            }
        }
        return bestKnown.map(canonicalMerchantName)
    }

    /// GH341：後加輪次嘅長複合詞（Round42 婚禮攝影費、
    /// Round59 定期存款利息）入咗 knownMerchants 之後，
    /// 同位置揀較長會搶走早期輪次定好嘅商戶名（Round25
    /// 婚禮攝影、Round24 定期存款）。抽取結果一律正規化
    /// 返早期商戶名，分類／學習規則唔分裂做兩個商戶；
    /// 全文關鍵字判斷唔受影響（訊息原文照舊有長複合詞）。
    private static func canonicalMerchantName(_ name: String) -> String {
        switch name {
        case "婚禮攝影費", "婚禮攝影費收入": return "婚禮攝影"
        case "定期存款利息", "定期存款利息收入": return "定期存款"
        // GH354：語言考試簡寫正規化返早期「考試費」
        // 商戶名，分類／學習規則唔分裂。
        case "雅思考試費", "雅思考試", "托福考試費",
             "托福考試", "IELTS考試費", "TOEFL考試費":
            return "考試費"
        // CI355：長複合詞正規化返早期商戶名（寵物火
        // 化費商戶「寵物」、高鐵車票商戶「高鐵」、
        // Netflix退款商戶「Netflix」）。
        case "寵物火化": return "寵物"
        case "高鐵車票": return "高鐵"
        case "Netflix退款": return "Netflix"
        default: return name
        }
    }

    /// GH325：泛稱字眼唔係商戶名（見 extractMerchant
    /// 後備註解）。標籤抽到「商戶：薪金」一樣唔算有商戶。
    private static let genericMerchantPhrases: Set<String> = [
        "薪金", "花紅", "現金回贈", "積分兌換現金回贈",
        "部分退款",
        // GH327：Round15 泛稱薪金用詞一樣唔係僱主名——
        // 「年終獎金／雙糧／工資／月薪／出糧／佣金／
        // 交通津貼／加班費／遣散費 HKD … 已入賬」同
        // 糧單「基本薪金…實收…」冇僱主標籤嗰陣跌做
        // 未知商戶＋待確認（unknown 分支自動標
        // needsReview），分類／方向照跟全文薪金關鍵
        // 字；有「僱主：ABC有限公司」標籤照抽僱主名。
        // 複合詞（外傭月薪／地產佣金／績效獎金…）係
        // 獨立 knownMerchants 條目，唔受影響；Round57
        // 裸簡寫商戶（日薪／三糧／勤工獎／職津…）唔
        // 入呢度，照舊抽到商戶。
        "出糧", "月薪", "工資", "雙糧",
        "年終獎金", "獎金", "佣金", "交通津貼",
        "加班費", "遣散費", "基本薪金",
        // GH339：「房屋津貼 HKD … 已入賬」係泛稱僱主
        // 收入，唔係商戶名——Round56 入咗 knownMerchants
        // 之後抽到商戶「房屋津貼」，Round23 規格要跌做
        // 未知商戶＋待確認（跟交通津貼一致）；分類／
        // 方向照跟全文 rentSalaryKeywords 歸薪金收入。
        // 「租金津貼／租金補貼」Round56 規格係商戶名，
        // 唔入呢度。
        "房屋津貼",
        // CI355：裸膳食津貼／長期服務金係泛稱僱主收
        // 入，唔係商戶名，跌未知商戶＋待確認（外傭膳
        // 食津貼／外傭長期服務金係獨立條目，照抽）。
        "膳食津貼", "長期服務金",
        // GH326：「支付寶增值 HKD 500，已由銀行戶口
        // 扣賬」係銀行→錢包轉賬，泛稱增值字眼唔係
        // 商戶名，跌做未知商戶＋待確認（跟 HKOvernight
        // ／Round12 規格）。只加中文泛稱呢個：裸簡寫
        // 「AlipayHK增值／PayMe增值／電子錢包增值」
        // Round60 規格係商戶名，唔郁。
        "支付寶增值"
    ]

    /// GH333：商戶係咪經英文動詞格式（Received from／
    /// Sent to／Paid to <名>）抽出、而且唔係已知商戶。
    /// 標籤抽取（商戶：／Payee:）唔入呢度，照舊跟既有
    /// 待確認規則。
    private static func isUnrecognisedVerbMerchant(
        merchant: String, lower: String
    ) -> Bool {
        let merchantLower = merchant.lowercased()
        let verbPattern = "(?:received\\s+from|sent\\s+to|paid\\s+to)"
            + "\\s*[:：]?\\s*"
            + NSRegularExpression.escapedPattern(for: merchantLower)
        guard lower.range(of: verbPattern,
                          options: .regularExpression) != nil
        else { return false }
        return !knownMerchants.contains {
            let known = $0.lowercased()
            return merchantLower == known
                || merchantLower.contains(known)
        }
    }

    private static func cleanMerchant(_ raw: String) -> String? {
        // 尾頭 emoji／符號（例如「🍔麥當勞」）唔係商戶名一部分，剝走。
        var text = raw.trimmingCharacters(
            in: CharacterSet(charactersIn: " \t\n\r,，。;；:：-").union(.symbols))
        // Parser round9：descriptor 前綴剝走（商戶
        // 學習用真名）：SQ *／PAYPAL *／GOOGLE * 星號
        // 形式唔分大小寫；POS／EC／INTL 裸前綴要全
        // 大寫先剝（「EC Cafe」呢類真名唔好食），
        // 連續前綴（INTL POS …）逐個剝。
        for _ in 0..<3 {
            let beforeStrip = text
            for prefix in ["SQ *", "SQ*", "PAYPAL *",
                           "PAYPAL*", "GOOGLE *", "GOOGLE*"]
            where text.lowercased()
                .hasPrefix(prefix.lowercased()) {
                text = String(text.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespaces)
                break
            }
            if text == beforeStrip {
                for prefix in ["POS ", "POS/", "POS*",
                               "EC ", "EC/", "EC*",
                               "INTL ", "INTL/", "INTL*"]
                where text.hasPrefix(prefix) {
                    text = String(text.dropFirst(prefix.count))
                        .trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            if text == beforeStrip { break }
        }
        // Parser round9：尾隨參考編號（「BLUE BOTTLE
        // 12345678」）唔係商戶名一部分，剝走先唔會
        // 俾下面長數字串守衛成個拒絕。
        if let refRange = text.range(
            of: #"\s+[0-9]{4,}$"#,
            options: .regularExpression) {
            text = String(text[..<refRange.lowerBound])
                .trimmingCharacters(in: .whitespaces)
        }
        // 去走尾隨嘅日期／時間字眼。
        for suffix in ["於", "在"] where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        // 英文 on/at 要係獨立字先剝，唔好食咗 AEON／AMAZON 尾兩個字母。
        for suffix in [" on", " at"] where text.lowercased().hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        // GH325：「商戶：百佳 部分退款」標籤捕獲會連埋
        // 退款字眼，剝走尾隨／開頭嘅「部分退款」剩真商戶；
        // 剩低正正係泛稱嗰陣唔算商戶名。
        for phrase in [" 部分退款", "部分退款"] where text.hasSuffix(phrase) {
            let stripped = String(text.dropLast(phrase.count))
                .trimmingCharacters(in: .whitespaces)
            if stripped.count >= 2 { text = stripped }
            break
        }
        if text.hasPrefix("部分退款 ") {
            text = String(text.dropFirst("部分退款 ".count))
                .trimmingCharacters(in: .whitespaces)
        }
        if genericMerchantPhrases.contains(text) { return nil }
        guard text.count >= 2, text.count <= 40 else { return nil }
        // 「向你付款」抽出嚟嘅「你付款」唔係商戶名（收款訊息）。
        if text == "你" || text.hasPrefix("你付款") || text.hasPrefix("你支付") { return nil }
        // Parser round9：英文標籤抽到嘅泛稱／代名詞
        // （sent to your email／merchant payment）唔係
        // 商戶名，跌做未知商戶＋待確認。
        let genericEnglish = ["payment", "merchant", "you",
                              "your email", "your account",
                              "your employer", "the merchant",
                              "bill payment", "transaction"]
        if genericEnglish.contains(text.lowercased())
            || text.lowercased().hasPrefix("your ") {
            return nil
        }
        let lower = text.lowercased()
        // 包含銀行／戶口字眼或者長數字串，多數唔係商戶名。
        // 到期／繳付／下期係期限指示字眼（例如裸「於下月到期日前
        // 繳付下期」冇請／將前綴嗰陣抽出嚟嘅成串），唔係商戶名；
        // 「繳費靈」係真商戶，所以唔擋「繳費」。
        let banned = ["信用卡", "戶口", "帳戶", "賬戶", "結餘", "餘額", "hkd", "hk$", "閣下", "本行", "銀行",
                      "到期", "繳付", "下期"]
        if banned.contains(where: { lower.contains($0) }) { return nil }
        if text.range(of: #"[0-9]{4,}"#, options: .regularExpression) != nil { return nil }
        // GH341：標籤抽到長複合詞一樣正規化（見
        // canonicalMerchantName）。
        return canonicalMerchantName(text)
    }

    // MARK: - 卡尾號

    private static func extractCardLast4(from message: String) -> String? {
        let nsMessage = message as NSString
        let patterns = [
            // 尾號後面接中文（「尾號9876於惠康…」）嗰陣 \b 唔成立，
            // 用 (?![0-9]) 確保唔係更長數字串嘅頭四位就夠。
            #"(?:尾四位|末四位|最後四位|尾號|尾号|尾)\s*[:：]?\s*([0-9]{4})(?![0-9])"#,
            #"(?:last\s*(?:4|four)\s*digits?|ending(?:\s+in)?)\s*[:：]?\s*([0-9]{4})(?![0-9])"#,
            // 遮罩格式容許連字號分隔：「xxxx-xxxx-xxxx-4321」「**** 4321」。
            #"[*＊xX•·●]{2,}[\s\-]*([0-9]{4})(?![0-9])"#,
            // 「信用卡4321」「卡號：4321」「card no. 4321」：卡字後面要
            // 直接跟尾號，唔可以隔住貨幣金額（「Card HKD 1234」嘅 1234
            // 係金額，唔係卡尾號，舊 \D{0,12} 寫法會誤捉）。
            #"(?:card|信用卡|卡號|卡号)\s*(?:no\.?|number)?\s*[:：#]?\s*([0-9]{4})(?![0-9])"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let fullRange = NSRange(location: 0, length: nsMessage.length)
            if let match = regex.firstMatch(in: message, range: fullRange), match.numberOfRanges > 1 {
                return nsMessage.substring(with: match.range(at: 1))
            }
        }
        return nil
    }

    // MARK: - 分類

    /// 商戶名優先分類表：淨係睇商戶名，唔睇全文。次序重要：飲食行先，
    /// 等「麥當勞用八達通付款」唔會因為全文有八達通而變交通。
    /// 便利店（7-Eleven／Circle K／OK 便利店）歸入便利店；「其他」一欄按本身性質分類
    ///（醫院／診所／藥房 → 醫療；中電／港燈／煤氣／水務 → 家居水電；
    /// Netflix／Spotify → 訂閱；戲院 → 娛樂）。
    // 英文 descriptor（銀行 SMS 常見 WATSONS／WELLCOME／CLP POWER 等）
    // 同中文名一齊入表，唔好全部跌做「其他」。娛樂／訂閱排喺購物之前：
    // 「百老匯院線」係戲院唔係電器舖，「APPLE.COM/BILL」係訂閱唔係購物。
    // Round9 expand 2：茶餐廳／冰室／燒味／粉麵／壽司／韓燒／火鍋／咖啡／手搖
    // → 餐飲；超市 → 超市；藥房（泛稱／中藥保健鏈）→ 醫療（萬寧／屈臣氏
    // 等個人護理鏈維持購物）；電器／傢俬／運動／玩具 → 購物；書店 → 教育
    // （跟種子數據誠品書店一致）；寵物 → 雜費（跟種子數據寵物店一致，
    // 寵物醫院／獸醫都歸雜費，唔污染人類醫療）；戲院／KTV／健身 → 娛樂
    // （健身用品店係購物，唔用裸「健身」做關鍵字）；美容／理髮 → 美容；
    // 診所／牙醫／中醫／物理治療 → 醫療。泛稱同連鎖名都入表，等方向
    // 唔肯定嗰陣 knownExpenseMerchant 都認到係消費商戶。
    // Round33 compile-time：closure-append 形式（語意同原本
    // `a + b + c` 串連完全一樣，元素／次序不變），避免長串連
    // 表令 type checker solver timeout。加新表請加多行 append。
    private static let merchantCategoryTable: [(ExpenseCategory, [String])] = {
        var v: [(ExpenseCategory, [String])] = []
        // Round21 自由工作營運開支（明確字眼，排喺餐飲之前）：
        // 「外賣袋／保溫袋」唔係餐飲外賣、「平台抽佣」唔係平台消費。
        // 設計費等服務費商戶名預設支出（請人做嘢）；入賬嗰陣
        // classify 收入預檢／parse 方向覆寫會拗返做薪金收入。
        v.append((.misc, {
            var k: [String] = []
            k += gigBusinessExpenseKeywords
            // Round32：副業入貨／檔租商戶名預設雜費支出。
            k += sideHustleExpenseKeywords
            // Round34：移民／簽證／護照商戶名預設雜費。
            k += immigrationCategoryKeywords
            // Round43：餐廳入貨／租金／人工／牌照商戶名
            // 預設雜費支出（classify 餐飲預檢行先按性質
            // 分，呢度係後備）。
            k += diningBusinessKeywords
            // Round44：超市入貨／街市檔租／租金人工牌照
            // 商戶名預設雜費支出（classify 買餸預檢行先按
            // 性質分，呢度係後備）。
            k += groceryBusinessKeywords
            // Round45：的士車租／小巴租金／車隊租金人工
            // 商戶名預設雜費支出（classify 交通預檢行先按
            // 性質分，呢度係後備）。
            k += transportBusinessKeywords
            // Round46：商舖水電／電訊公司租金人工商戶名
            // 預設雜費支出（classify 水電預檢行先按性質
            // 分，呢度係後備）。
            k += utilitiesBusinessKeywords
            // Round47：零售租金人工商戶名預設雜費支出
            // （classify 購物預檢行先按性質分，呢度係後
            // 備）。
            k += shoppingBusinessKeywords
            // Round48：娛樂場所租金人工商戶名預設雜
            // 費支出（classify 娛樂預檢行先按性質
            // 分，呢度係後備）。
            k += entertainmentBusinessKeywords
            // Round49：美容院髮廊租金人工商戶名預設
            // 雜費支出（classify 美容預檢行先按性質
            // 分，呢度係後備）。
            k += beautyBusinessKeywords
            // Round50：診所醫院藥房租金人工商戶名預
            // 設雜費支出（classify 醫療預檢行先按性
            // 質分，呢度係後備）。
            k += medicalBusinessKeywords
            // Round51：寵物店獸醫診所租金人工商戶名
            // 預設雜費支出（classify 寵物預檢行先按性
            // 質分，呢度係後備）。
            k += petBusinessKeywords
            // Round52：派對聚會場地租金人工商戶名預
            // 設雜費支出（classify 社交預檢行先按性質
            // 分，呢度係後備）。
            k += socialBusinessKeywords
            // Round53：培訓教育中心租金人工企業培訓商
            // 戶名預設雜費支出（classify 教育預檢行先
            // 按性質分，呢度係後備）。
            k += educationBusinessKeywords
            // Round54：旅行社酒店航空公司租金人工企
            // 業出差商戶名預設雜費支出（classify 旅
            // 行預檢行先按性質分，呢度係後備）。
            k += travelBusinessKeywords
            // Round55：訂閱平台串流公司租金人工商戶
            // 名預設雜費支出（classify 訂閱預檢行先按
            // 性質分，呢度係後備）。
            k += subscriptionBusinessKeywords
            // Round56：寫字樓商用租金商戶名預設雜費支
            // 出（classify 租金預檢行先按性質分，呢度
            // 係後備）。
            k += rentBusinessKeywords
            // Round57：人工成本招聘費商戶名預設雜費支
            // 出（classify 薪金預檢行先按性質分，呢度
            // 係後備）。
            k += salaryBusinessKeywords
            return k
        }()))
        v.append((.dining, {
            var k: [String] = []
            k += ["麥當勞", "mcdonald", "kfc", "肯德基", "大家樂", "大快活", "吉野家", "美心", "譚仔", "一蘭", "元氣壽司", "爭鮮", "星巴克", "starbucks", "pacific coffee", "茶餐廳", "壽司", "拉麵", "快餐", "外賣", "foodpanda", "food panda", "deliveroo", "keeta", "uber eats", "cafe de coral", "fairwood", "maxims", "tamjai", "yoshinoya", "tsui wah", "cafe",
                // 茶餐廳／冰室
                "翠華", "蘭芳園", "華嫂", "冰室", "冰廳", "牛奶公司", "檀島", "餐廳", "酒樓", "飯店", "食肆", "薩莉亞", "saizeriya", "茶木", "飯堂",
                // Round20：學校小食部係校園即食，歸餐飲（學校收嘅
                // 午膳費先歸教育，見下面教育排）。
                "小食部",
                // 燒味／粉麵
                "燒味", "燒臘", "燒鵝", "叉燒", "棋哥", "鏞記", "再興", "龍邦", "粉麵", "米線", "雲吞", "車仔麵", "牛腩", "麵家", "麵店", "麵館", "南記", "雲桂香", "三哥", "麥奀", "池記", "何洪記", "沾仔記", "擔擔麵", "魚蛋粉",
                // 壽司／韓燒／火鍋
                "壽司郎", "sushiro", "板前", "千兩", "sen-ryo", "德美", "刺身", "鮨", "日本料理", "丼", "韓燒", "韓烤", "燒肉", "燒烤", "串燒", "炑八", "喜來稀肉", "牛角", "gyu-kaku", "gyukaku", "barbecue", "bbq", "火鍋", "邊爐", "牛大人", "海底撈", "haidilao", "湊湊", "一鍋堂", "牛站", "雞煲", "涮涮鍋", "shabu", "麻辣燙",
                // 咖啡／手搖
                "咖啡", "coffee", "espresso", "arabica", "blue bottle", "pret a manger", "cupping room", "elephant grounds", "手搖", "茶飲", "珍珠奶茶", "奶茶", "貢茶", "gong cha", "天仁茗茶", "茗茶", "吃茶三千", "老虎堂", "tiger sugar", "鹿角巷", "the alley", "喜茶", "heytea", "奈雪", "一芳", "春水堂", "幸福堂", "迷客夏", "珍煮丹", "丸作", "bubble tea", "milk tea"]
            // Round43：餐飲品牌／泛稱菜式餐種商戶名預設
            // 餐飲（classify 餐飲預檢行先按性質分，呢度
            // 係後備；買餸超市／廚具購物／烹飪班教育／
            // 壽宴社交唔入呢排）。
            k += diningBrandKeywords
            k += diningExpenseKeywords
            return k
        }()))
        // Round18 寵物服務（明確字眼，排喺交通／美容／購物／醫療之前）：
        // 「寵物美容」唔係人類美容、「動物醫院／veterinary」唔係人類醫療、
        // 「寵物的士」唔係一般交通、「貓奶粉」唔係嬰兒奶粉（超市）、
        // 「寵物玩具」唔係一般玩具購物。淨係明確寵物字眼先入呢排，
        // 裸「寵物」留返下面主排，唔搶「寵物咖啡店」嘅餐飲（餐飲排先）。
        v.append((.misc, ["動物醫院", "動物診所", "動物醫療", "動物牙科", "動物物理治療",
            "貓醫院", "狗醫院", "獸醫", "愛護動物協會", "spca",
            "veterinary", "animal hospital", "animal clinic",
            "vet clinic", "vet centre", "vet center",
            "creature comforts", "pets central", "pet central",
            "寵物美容", "寵物沖涼", "寵物剪毛", "寵物造型", "剪毛",
            "pet grooming", "dog grooming", "cat grooming",
            "寵物寄宿", "寵物寄養", "寵物酒店", "寵物託管", "寵物保姆",
            "寵物訓練", "狗隻訓練", "犬隻訓練", "dog training",
            "pet boarding", "dog boarding", "pet hotel",
            "pet sitting", "pet sitter", "doggy daycare",
            "寵物保險", "pet insurance", "寵物的士", "pet taxi", "寵物接送",
            "貓奶粉", "狗奶粉", "寵物奶粉",
            "寵物玩具", "貓玩具", "狗玩具", "寵物百貨", "寵物電器"]))
        // Round19 長者交通（排喺長者醫療之前）：樂悠咭係長者八達通、
        // 復康巴士係接載服務，唔好俾下面「復康」醫療字眼搶走。
        v.append((.transport, ["樂悠咭", "joyyou", "復康巴士", "長者乘車", "兩蚊乘車",
            // Round20：學生八達通係交通付款工具，商戶名
            // 本身就係佢嗰陣歸交通（增值上面已先判轉賬）。
            "學生八達通", "個人八達通", "學生乘車", "學生車費",
            "student octopus"]))
        // Round19 長者／父母照顧（明確字眼，排喺超市／購物／美容／
        // 家居之前）：護老院／陪診／平安鐘歸醫療（同父母醫療開支
        // 一齊計）；「成人尿片」唔係嬰兒尿片（超市）、「營養奶粉／
        // 安素」唔係超市奶粉、醫療類保險（住院／危疾／自願醫保）
        // 歸醫療唔歸家居一般保險。裸「護理」唔入呢排，留返主醫療
        // 排，等「美容護理中心」照歸美容。
        v.append((.medical, {
            var k: [String] = []
            k += ["護老院", "安老院", "老人院", "護老中心", "安老中心",
                "日間護理", "長者護理", "長者日間", "陪診", "私家看護",
                "上門護理", "家居照顧", "長者中心", "長者健康",
                "平安鐘", "長者安居", "耆康", "長者膳食", "送飯服務",
                "成人尿片", "成人紙尿", "營養奶粉", "營養補充",
                "安素", "加營素", "ensure",
                "助聽器", "輪椅", "配眼鏡", "老花眼鏡", "驗眼",
                "視光中心", "住院保險", "危疾保險", "自願醫保", "vhis",
                "醫療保險", "癌症保險", "心臟病保險",
                "中風保險", "傷殘保險", "收入保障保險",
                "長期護理保險", "生育保險", "孕婦保險",
                "團體醫療保險", "health insurance",
                "medical insurance", "hospital insurance",
                "critical illness",
                "長者醫療券", "醫療券",
                "nursing home", "elderly care", "elderly health",
                "hearing aid", "wheelchair"]
            // Round35：院舍／社區照顧／暫託／認知障礙
            // 商戶名預設醫療，排喺家居搬屋按金之前，
            // 「院舍按金」唔俾裸「按金」搶做家居。
            k += elderlyCareCategoryKeywords
            return k
        }()))
        v.append((.transport, {
            var k: [String] = []
            k += ["港鐵", "mtr", "九巴", "城巴", "新巴", "電車", "渡輪", "天星", "的士", "uber", "小巴", "停車場", "隧道", "油站", "kmb", "citybus", "tramways", "star ferry", "hktaxi", "shell", "airport express", "機場快綫", "停車", "泊車", "易通行", "tunnel", "toll", "parking",
                // Round21：gig 送遞平台（俾錢叫車嗰陣）／電單車開支。
                "lalamove", "gogox", "電單車"]
            // Round22：車主養車開支（油費／充電／車位／隧道／牌費／
            // 車保／維修驗車／罰款／租車車貸）一律交通，排喺美容／
            // 購物／家居保險之前，「汽車美容／車保」唔俾搶走。
            k += carExpenseKeywords
            // Round45：日常交通品牌（輕鐵嶼巴專線小巴新
            // 渡輪街渡金巴高鐵飛的穿梭巴士）商戶名預設交
            // 通（classify 交通預檢行先按性質分，呢度係後
            // 備；車費月票泛稱唔入商戶表，靠預檢同全文鏡
            // 像認，唔好俾英文 fare 子字串誤中商戶名）。
            k += transportBrandKeywords
            // Round54：機票航班航空公司高鐵船票／退
            // 款商戶名預設交通（classify 旅行預檢行
            // 先按性質分，呢度係後備；津貼薪金唔入呢
            // 排，歸薪金）。
            k += travelTransportKeywords
            k += travelTransportIncomeKeywords
            return k
        }()))
        v.append((.convenience, ["7-eleven", "7-11", "7仔", "circle k", "circlek", "ok便利店", "ok 便利店", "便利店", "vango", "van go"]))
        v.append((.supermarket, {
            var k: [String] = []
            k += ["百佳", "惠康", "一田", "aeon", "759", "market place", "marketplace", "city'super", "大生", "uny", "wellcome", "parknshop", "citysuper", "yata", "donki", "best mart", "驚安之殿堂", "ds groceries", "tesco", "街市", "超市", "超級市場", "supermarket", "佳寶", "u購", "u select", "uselect", "華潤萬家", "vanguard", "優品360", "阿信屋", "雜貨", "永旺", "groceries",
                // Round17 家庭買餸／嬰兒用品
                "買餸", "奶粉", "尿片", "尿布"]
            // Round26：育兒消耗品歸超市（嬰兒用品店先歸購物）。
            k += babySupermarketKeywords
            // Round44：買餸品牌／街市檔口商戶名預設超市
            // （classify 買餸預檢行先按性質分，呢度係後
            // 備；食材日用品泛稱唔入商戶表，靠預檢同全文
            // 鏡像認，唔好俾英文食材子字串誤中商戶名）。
            k += groceryBrandKeywords
            return k
        }()))
        v.append((.entertainment, {
            var k: [String] = []
            k += ["戲院", "cinema", "cinemas", "百老匯院線", "嘉禾院線", "英皇戲院", "golden harvest", "海洋公園", "ocean park", "迪士尼", "disneyland", "klook", "kkday", "steam", "playstation", "neway",
                // 戲院／KTV／健身（健身用品店唔中呢度，歸購物）
                "影院", "電影院", "broadway circuit", "mcl", "ktv店", "ktv房", " ktv", "ktv ", "卡拉ok", "karaoke", "red mr", "唱k", "健身中心", "健身室", "健身會所", "健身月費", "健身年費", "fitness", "gym", "舒適堡", "go24", "體育館",
                // Round41：健身品牌／康文署場地／賽事報名商戶
                // 名預設娛樂（classify 健身預檢行先按性質分，
                // 呢度係後備。裸「健身／瑜伽」唔入表：健身用
                // 品店／瑜伽墊要歸購物，靠預檢用品先判）。
                "pure fitness", "pure yoga", "physical fitness",
                "anytime fitness", "24/7 fitness", "fitness first",
                "snap fitness", "crossfit", "康文署", "smartplay",
                "羽毛球場", "網球場", "壁球場", "游泳池",
                "私人教練", "健身教練", "馬拉松報名", "攀石場",
                "泰拳館", "保齡球場", "溜冰場"]
            // Round48：戲院售票場館主題公園 KTV 機
            // 舖課金商戶名預設娛樂（classify 娛樂預檢
            // 行先按性質分，呢度係後備；串流訂閱／周
            // 邊購物唔入呢排）。
            k += entertainmentBrandKeywords
            k += entertainmentExpenseKeywords
            k += entertainmentIncomeKeywords
            // Round54：旅行開支酒店民宿旅行團景點郵
            // 輪／退款商戶名預設娛樂（classify 旅行
            // 預檢行先按性質分，呢度係後備；津貼薪金
            // 唔入呢排，歸薪金。寵物酒店排喺上面雜
            // 費、婚宴酒店靠婚禮預檢社交）。
            k += travelLeisureKeywords
            k += travelLeisureIncomeKeywords
            return k
        }()))
        v.append((.subscription, {
            var k: [String] = []
            k += ["nowtv", "microsoft365", "netflix", "spotify", "disneyplus", "youtube", "apple.com/bill", "now tv", "viu premium", "openai", "microsoft 365", "adobe", "icloud",
                // Round48：串流影視音樂商戶名預設訂閱
                // （classify 娛樂預檢行先按性質分，呢度係
                // 後備）。
                "disney+", "mytvsuper", "hbo max",
                "prime video", "apple tv+", "kkbox",
                "joox", "串流訂閱", "影視訂閱",
                // Round21：自由工作軟件訂閱。
                "canva", "figma", "notion", "chatgpt", "軟件訂閱", "軟體訂閱", "軟件月費"]
            // Round55：訂閱費自動續訂影視音樂雲端軟
            // 件 AI 遊戲報紙雜誌／退款商戶名預設訂閱
            // （classify 訂閱預檢行先按性質分，呢度係
            // 後備；津貼薪金唔入呢排，歸薪金）。
            k += subscriptionExpenseKeywords
            k += subscriptionIncomeKeywords
            return k
        }()))
        // Round27：裝修工程服務歸家居水電，排喺購物之前：
        // 「油漆工程／磁磚工程」唔俾下面油漆／磁磚材料
        // 購物搶走。室內設計費含「設計費」會先中上面雜費
        // 排，classify 裝修預檢會拗返做家居。
        v.append((.home, renovationHomeTableKeywords))
        // 美容／理髮：排喺購物之前，明確寫美容／髮型嘅商戶贏個人護理鏈名。
        v.append((.beauty, {
            var k: [String] = []
            k += ["美容", "美甲", "修甲", "salon", "理髮", "髮型", "髮廊", "美髮", "剪髮", "barber", "化妝品", "護膚", "facial", "脫毛", "瘦身", "水療", "足浴"]
            // Round47：化妝品護膚品香水美容院商戶名預設
            // 美容（classify 購物預檢行先按性質分，呢度
            // 係後備）。
            k += shoppingBeautyKeywords
            // Round49：美容品牌／剪髮染髮美甲脫毛醫
            // 美／退款商戶名預設美容（classify 美容預
            // 檢行先按性質分，呢度係後備；津貼薪金唔
            // 入呢排，歸薪金）。
            k += beautyBrandKeywords
            k += beautyExpenseKeywords
            k += beautyIncomeKeywords
            return k
        }()))
        // Round26：童裝／嬰兒衫歸服飾，唔跌去購物／其他。
        v.append((.clothing, {
            var k: [String] = []
            k += babyClothingKeywords
            // Round47：買衫衫褲鞋襪手袋商戶名預設服飾
            // （classify 購物預檢行先按性質分，呢度係後
            // 備）。
            k += shoppingClothingKeywords
            return k
        }()))
        v.append((.shopping, {
            var k: [String] = []
            k += ["屈臣氏", "莎莎", "萬寧", "uniqlo", "豐澤", "百老匯", "淘寶", "hktvmall", "watsons", "mannings", "sasa", "matsukiyo", "松本清", "japan home", "日本城", "miniso", "名創優品", "優之良品", "優衣庫", "無印良品", "applestore", "fortress", "broadway", "apple store", "amazon", "ikea", "muji", "decathlon", "taobao", "拼多多", "pinduoduo", "zalora", "zara",
                // 電器／傢俬／運動／玩具
                "電器", "蘇寧", "suning", "衛訊", "小米之家", "mi store", "xiaomi", "傢俬", "家具", "furniture", "宜家", "實惠", "pricerite", "家居用品", "家品", "迪卡儂", "健身用品", "運動用品", "體育用品", "運動店", "體育店", "gigasports", "sportshouse", "運動家", "馬拉松體育", "nike", "adidas", "玩具", "toys r us", "樂高", "lego", "模型店", "扭蛋", "百貨",
                // Round31：慈善機構二手店買嘢係購物，唔係捐款。
                "二手店", "二手商店",
                // Round32：Carousell／旋轉拍賣裸名預設買嘢購物；
                // 賣出收入有收入複合詞，classify 副業預檢拗薪金。
                "carousell", "旋轉拍賣",
                // Round21：工作器材購買歸購物（同電器一致）。
                "攝影器材", "器材費", "相機", "鏡頭"]
            // Round26：嬰兒車／安全座椅／母嬰用品店歸購物。
            k += babyShoppingKeywords
            // Round27：窗簾燈飾／建材五金／磁磚地板潔具
            // 材料歸購物（工程服務喺上面家居排先判）。
            k += renovationShoppingKeywords
            // Round43：廚具餐具咖啡豆茶葉酒舖商戶名預設
            // 購物（classify 餐飲預檢行先，呢度係後備）。
            k += diningShoppingKeywords
            // Round47：百貨商場網購電器品牌／購物泛稱／
            // 退款商戶名預設購物（classify 購物預檢行
            // 先，呢度係後備；津貼薪金唔入呢排，歸薪
            // 金）。
            k += shoppingBrandKeywords
            k += shoppingExpenseKeywords
            k += shoppingIncomeKeywords
            return k
        }()))
        // 寵物：排喺醫療之前，寵物醫院／獸醫診所歸雜費唔歸醫療。
        // Round18 擴充：香港寵物連鎖／網店、糧食罐頭零食、貓砂尿墊、
        // 智能用品（小佩 Petkit）、常見糧食品品牌、領養／善終。
        // 唔用裸「pet／vet」做關鍵字（carpet／petrol／velvet 會誤中）。
        v.append((.misc, ["寵物", "q-pets", "pet shop", "petshop", "-pets", " pets", "pets ",
            "whiskers n paws", "whiskers & paws", "寵物國度", "寵物城",
            "petsorder", "pet planet", "pet store", "pet supplies",
            "pet food", "pet care", "pet mart", "petco", "petsmart",
            "貓糧", "狗糧", "貓砂", "寵物食品", "寵物用品",
            "貓罐頭", "狗罐頭", "主食罐", "副食罐", "貓乾糧", "狗乾糧", "濕糧",
            "貓條", "貓零食", "狗零食", "寵物零食", "豆腐砂", "狗尿墊",
            "逗貓棒", "貓抓板", "貓爬架", "貓草", "貓薄荷",
            "寵物驅蟲", "貓驅蟲", "狗驅蟲", "除蚤", "防蚤",
            "智能貓砂機", "自動餵食器", "寵物飲水機", "petkit", "小佩",
            "royal canin", "orijen", "acana", "ziwi", "whiskas",
            "pedigree", "purina", "愛肯拿", "偉嘉", "希爾思", "希爾斯",
            "動物領養", "寵物善終", "寵物火化"]))
        v.append((.medical, {
            var k: [String] = []
            k += ["救護車", "醫院", "診所", "藥房", "牙科", "牙醫", "hospital", "clinic", "pharmacy", "healthcare", "dental",
                // 診所／牙醫／中醫／物理治療／藥房鏈
                "中醫", "物理治療", "physio", "physical therapy", "針灸", "跌打", "骨傷", "中藥", "藥行", "龍豐", "華潤堂", "余仁生", "位元堂", "維特健靈", "馬百良", "濟生堂", "gleneagles", "eu yan sang", "wai yuen tong", "vita green", "醫療", "醫務", "卓健", "醫思", "專科", "眼科", "皮膚科", "婦科", "兒科", "耳鼻喉", "箍牙", "植牙", "洗牙", "心理治療",
                // Round19 長者／父母醫療：公立門診覆診、檢查、復康、
                // 慢性病用品、牙眼耳。以前「普通科門診／急症室／覆診／
                // 住院／驗血／身體檢查／職業治療」全部跌做其他。
                // 「護理中心／護理員」放主排（美容排先）：美容護理歸
                // 美容，淨護理中心先歸醫療。
                "門診", "急症室", "覆診", "住院", "手術", "配藥", "藥物",
                "西藥", "處方藥", "驗血", "身體檢查", "健康檢查", "體檢",
                "磁力共振", "超聲波", "大腸鏡", "胃鏡", "心電圖",
                "骨質密度", "職業治療", "言語治療", "復康", "護理中心",
                "護理員", "老人科", "老年科", "骨科", "心臟科", "精神科",
                "腫瘤科", "泌尿科", "腸胃科", "腦神經", "假牙", "杜牙根",
                "白內障", "青光眼", "黃斑", "助行器", "拐杖", "血壓計",
                "血糖機", "血糖試紙", "保健品", "維他命", "鈣片", "魚油",
                "葡萄糖胺", "益生菌", "化療", "電療", "洗腎", "透析",
                "糖尿", "血壓藥",
                "疫苗", "衞生署", "衛生署", "醫管局", "ha go",
                "occupational therapy", "speech therapy", "rehabilitation",
                "health check", "blood test", "mri scan", "ct scan",
                "ultrasound", "endoscopy", "colonoscopy", "cataract",
                "vaccination"]
            // Round26：產檢／分娩／母嬰健康院歸醫療。
            k += babyMedicalKeywords
            // Round50：醫療機構／睇醫生診金藥費牙醫
            // 中醫體檢疫苗／退款商戶名預設醫療
            // （classify 醫療預檢行先按性質分，呢度
            // 係後備；津貼薪金唔入呢排，歸薪金）。
            k += medicalBrandKeywords
            k += medicalExpenseKeywords
            k += medicalIncomeKeywords
            return k
        }()))
        // Round51：寵物品牌／毛孩貓糧獸醫寵物美容
        // 寄宿／退款商戶名預設雜費（classify 寵物預
        // 檢行先按性質分，呢度係後備；津貼薪金唔入
        // 呢排，歸薪金）。排喺餐飲之後，寵物咖啡店
        // 照歸餐飲。
        v.append((.misc, {
            var k: [String] = []
            k += petBrandKeywords
            k += petExpenseKeywords
            k += petIncomeKeywords
            return k
        }()))
        // Round20 學生開支：學校收嘅錢（學費／校服／書簿／校巴／
        // 午膳費／考試費／交流團／宿舍費）同補習興趣班一齊歸教育。
        // 以前小學／中學／校服／教科書／功課輔導／考試費／考評局／
        // 校巴／午膳費／學生宿舍／影印費全部跌做其他。裸「學生」
        // 唔入表（學生八達通交通、學生資助薪金、學生宿舍教育
        // 分開判），裸「班」都唔入（航班唔係興趣班）。
        v.append((.education, {
            var k: [String] = []
            k += ["學費", "學校", "幼稚園", "補習", "教育", "課程", "大學", "school", "tuition", "kindergarten", "書簿", "校車", "托兒", "興趣班",
                // 學校／大專
                "小學", "中學", "幼兒園", "學院", "書院", "專上學院",
                "職業訓練局", "副學士", "高級文憑", "學士學位",
                "留位費", "入學申請", "申請入學", "入學註冊",
                "學分費", "科目費", "實驗費", "學生證", "學生保險",
                "學童保險", "學生貸款", "學貸",
                // 校服／書簿文具／校巴午膳
                "校服", "體育服", "校呔", "書包", "教科書", "參考書",
                "練習簿", "作業簿", "功課簿", "默書簿", "生字簿", "書展",
                "校巴", "保姆車", "學生接送", "午膳費", "膳食費",
                "課後託管", "學童託管",
                // 補習／興趣班／考試
                "功課輔導", "功課班", "補習老師", "私人補習", "溫習班",
                "操卷班", "呈分試", "升中面試", "面試班",
                "英語班", "英文班", "數學班", "中文班", "普通話班",
                "編程班", "音樂班", "鋼琴班", "小提琴班", "游泳班",
                // Round42 sweep：兒童瑜伽／健身／攀石班係興
                // 趣班教育（fitnessKind 已排除，呢度係後備）。
                "兒童瑜伽班", "兒童健身班", "兒童攀石班",
                "兒童瑜伽", "兒童健身",
                "畫班", "舞蹈班", "芭蕾舞班", "跆拳道班", "空手道班",
                "棋藝班", "科學班", "stem班", "電子學習", "網上學習",
                "考試費", "考試報名", "考評局", "hkeaa", "hkdse",
                "dse考試", "ielts", "toefl", "雅思", "托福",
                "tutorial", "tutoring",
                // 學校活動／大專生活
                "課外活動", "校外活動", "交流團", "遊學團", "考察團",
                "學校旅行", "畢業袍", "畢業相", "畢業禮", "謝師宴",
                "迎新營", "宿營", "學會費", "學生會費",
                "學生宿舍", "宿舍費", "宿費", "student hall", "hall fee",
                "影印費", "列印費", "打印費", "圖書館罰款",
                // 書店
                "書店", "書局", "誠品", "eslite", "印書館", "bookstore", "page one", "文具"]
            // Round26：託嬰／育嬰園／playgroup 歸教育。
            k += babyEducationKeywords
            // Round37：學校雜費／債券／家教會／暑期班同
            // 退款商戶名預設教育（classify 學校預檢行先，
            // 呢度係後備；津貼唔入呢排，歸薪金）。
            k += schoolExpenseKeywords
            k += schoolRefundKeywords
            // Round43：烹飪班廚藝課程商戶名預設教育
            // （classify 餐飲預檢行先，呢度係後備）。
            k += diningEducationKeywords
            // Round53：教育開支網課培訓進修教材講座／
            // 退款商戶名預設教育（classify 教育預檢行
            // 先，呢度係後備；津貼講師收入唔入呢排，
            // 歸薪金）。
            k += educationExpenseKeywords
            k += educationIncomeKeywords
            return k
        }()))
        v.append((.home, {
            var k: [String] = []
            k += ["中電", "港燈", "煤氣", "水務", "clp", "hk electric", "hong kong electric", "towngas", "water supplies", "hkbn", "香港寬頻", "香港電訊", "3香港", "3hk", "數碼通", "smartone", "property management", "電話費", "管理費", "電費", "水費", "煤氣費", "寬頻", "保險", "保費", "差餉", "地租", "地政總署", "insurance", "management fee",
                // Round17 家庭開支：家用／交租／供樓／水電煤／家傭
                // （「家用電器」含「電器」排喺購物表先，唔會中呢度）
                "家用", "交租", "房租", "租屋", "供樓", "按揭", "水電煤", "家傭", "外傭", "工人姐姐",
                // Round19 供養父母同家用一樣歸家居（父母醫療費含
                // 醫療／覆診等字眼會先中醫療排，唔入呢度）。
                "孝親", "供養父母", "贍養費",
                // Round20：零用錢同家用一樣歸家居（俾仔女／收到都係）。
                "零用錢"]
            // Round23：業主／按揭開支一律家居水電（供樓／按揭保險／
            // 火險／大廈維修／裝修／地產佣金／收租），排喺購物之後：
            // 傢俬／家居用品照歸購物，唔俾呢度搶走。
            k += homeownerExpenseKeywords
            // Round26：陪月／月子中心歸家居水電（跟家傭一致）。
            k += babyHomeKeywords
            // Round33：搬屋／迷你倉／按金商戶名預設家居。
            k += movingCategoryKeywords
            // Round36：外傭月薪／中介費／保險商戶名預設
            // 家居（classify 外傭預檢行先，呢度係後備）。
            k += domesticHelperCategoryKeywords
            // Round40：一般／人壽／儲蓄／旅遊／意外／責
            // 任／勞工保險同保險品牌商戶名預設家居水電
            // （classify 保險預檢行先按性質分，呢度係後
            // 備。品牌名唔入表：宏利強積金／宏利基金認購
            // 唔可以因為商戶表「宏利」變家居保險，品牌
            // 商戶靠 classify 保險預檢同 isKnownExpenseMerchant
            // 嘅 insuranceKind 字界判斷認。
            k += ["人壽保險", "壽險", "儲蓄保險", "意外保險",
                "旅遊保險", "責任保險", "勞工保險",
                "僱員補償保險", "團體保險", "商舖保險"]
            // Round46：水電煤寬頻電話品牌／泛稱／退款商
            // 戶名預設家居水電（classify 水電預檢行先，
            // 呢度係後備；補貼薪金唔入呢排，歸薪金）。
            k += utilitiesCategoryKeywords
            // Round56：住宅租金交租公屋劏房／租金退款
            // 收租商戶名預設家居水電（classify 租金預
            // 檢行先按性質分，呢度係後備；津貼薪金唔
            // 入呢排，歸薪金）。
            k += rentExpenseKeywords
            k += rentIncomeKeywords
            return k
        }()))
        // Round17 利是／人情歸社交（同種子數據一致），以前跌做其他。
        // Round25：婚禮開支／禮金收入一律社交（預檢喺 classify
        // 行先，呢度係商戶名本身中婚禮字眼嗰陣嘅後備）。
        v.append((.social, {
            var k: [String] = []
            k += ["利是", "紅包", "人情", "帛金", "賀禮", "滿月酒", "飲宴"]
            k += weddingCategoryKeywords
            // Round26：滿月／百日宴歸社交（跟滿月酒一致）。
            k += babySocialKeywords
            // Round38：殯儀費／龕位／花圈同收到帛金／退款
            // 商戶名預設社交（classify 喪禮預檢行先，呢度
            // 係後備；殮葬費津貼唔入呢排，歸薪金）。
            k += funeralExpenseKeywords
            k += funeralIncomeKeywords
            // Round43：壽宴生日宴入伙宴商戶名預設社交
            // （classify 餐飲預檢行先，呢度係後備）。
            k += diningSocialKeywords
            // Round52：利是聚會派對送禮夾錢／收利是
            // 退款商戶名預設社交（classify 社交預檢行
            // 先，呢度係後備；津貼開工利是唔入呢排，
            // 歸薪金）。
            k += socialExpenseKeywords
            k += socialIncomeKeywords
            return k
        }()))
        // Round39：律師費／訴訟費／賠償金商戶名預設其他
        // （classify 法律預檢行先，呢度係後備，排最後唔
        // 搶買樓律師費家居／移民律師費雜費／證婚律師費
        // 社交／定額罰款交通／圖書館罰款教育）。
        v.append((.other, {
            var k: [String] = []
            k += legalExpenseKeywords
            k += legalIncomeKeywords
            return k
        }()))
        return v
    }()

    /// 付款方式字：分類嗰陣要剔走，付款方式唔參與分類。
    private static let paymentMethodWords = [
        // Round19：樂悠咭係長者八達通，係付款方式唔係商戶名。
        "八達通", "octopus", "樂悠咭", "joyyou", "mox", "wechat", "微信", "alipay", "支付寶", "payme", "銀包", "wallet", "apple pay"
    ]

    /// 商戶名係咪真名（唔係「未知商戶」／付款方式本身／OCR 佔位名）。
    /// v4.1.7：AI 自動商家分類只會問真名商戶——冇名就冇得問。
    static func isRealMerchantName(_ merchant: String) -> Bool {
        // Round53 fuzz3：身份比對跟 LedgerSearch 同一把尺
        // （剝不可見格式字元＋全形／簡繁／大小寫 folding）。
        // 以前淨係簡繁＋trim：「未知商戶\u{200B}」唔等於
        // 「未知商戶」變真商戶，round37 未知＋未知收緊俾佢
        // 繞過，兩筆未知消費跨來源照合併食一筆；「ＭＯＸ」／
        // 「ＷＡＬＬＥＴ」全形付款方式名同樣變真商戶。
        let name = LedgerSearch.normalized(merchant)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return false }
        if name == LedgerSearch.normalized(unknownMerchant) { return false }
        // 英文介面佔位名（CaptureViews fallback／Gemini 草稿）
        // 同中文佔位名一樣唔係真商戶，唔好俾合併當商戶證據。
        if name == "收據消費" || name == "銀行轉賬" || name == "語音入帳"
            || name == "unknown merchant" || name == "unknown"
            || name == "receipt purchase" || name == "bank transfer"
            || name == "voice entry" { return false }
        // ASCII 付款方式字要成個 token 先算：以前 substring
        // 比對令「Moxie」（真商戶）含 mox、「Wallette」含
        // wallet 都判非真名，合併嗰陣俾未知嗰邊當互補證據
        // 食咗、AI 分類又唔問。中文付款字照舊 contains
        // （「學生八達通」唔係商戶名，現有期望不變）。
        let tokens = name.split(whereSeparator: {
            !($0.isLetter || $0.isNumber)
        }).map(String.init)
        // 連寫付款方式 descriptor（WECHATPAY／ALIPAYHK／
        // APPLEPAY）token 化之後對唔上單字表，逐個認。
        let joinedPaymentTokens: Set<String> = [
            "wechatpay", "alipayhk", "applepay", "octopuscard",
            "joyyoucard", "moxbank"
        ]
        if tokens.contains(where: { joinedPaymentTokens.contains($0) }) {
            return false
        }
        for word in paymentMethodWords {
            if word.allSatisfy({ $0.isASCII }) {
                if word.contains(" ") {
                    if name.contains(word) { return false }
                } else if tokens.contains(word) {
                    return false
                }
            } else if name.contains(word) {
                return false
            }
        }
        // 卡名／戶口名商戶（「信用卡」「銀行」「現金」）都唔係真商戶名，
        // 合併嗰陣要俾真名嗰邊升級，AI 分類都唔使問。
        let accountNameWords = ["信用卡", "銀行", "現金", "credit card", "debit card"]
        if accountNameWords.contains(where: { name.contains($0) }) { return false }
        return true
    }

    // Round62：便利店／藥妝複合交易按性質分，唔俾商戶名搶走——
    // 便利店代繳水電煤電話寬頻係家居水電（唔係便利店消費）、
    // 便利店買遊戲點數卡係娛樂、萬寧／屈臣氏藥房配藥買藥係
    // 醫療（藥妝鏈買藥妝先係購物）、超市買藥妝日用品照超市、
    // 裸藥妝／藥妝店係美容。便利店增值八達通唔入呢度，照舊
    // isOctopusTopUp 轉賬交通；薪金工資收入佣金獎金津貼唔入，
    // 照跟薪金。以前各 kind 嘅零售商戶排除令「7-Eleven代繳
    // 電費」跌便利店、「便利店買遊戲點數卡」跌便利店、
    // 「萬寧藥房配藥」跌購物、「OK便利店／CircleK／7仔」
    // 無空格寫法更係未知商戶。
    private static let convenienceMerchantKeywords = [
        "7-eleven", "7-11", "7仔", "circle k", "circlek",
        "ok便利店", "ok 便利店", "便利店", "vango", "van go"
    ]
    private static let pharmacyChainKeywords = [
        "萬寧", "屈臣氏", "mannings", "watsons",
        "松本清", "matsukiyo"
    ]
    private static func conveniencePharmacyCategory(
        merchantLower: String, in lower: String
    ) -> ExpenseCategory? {
        let text = merchantLower + " " + lower
        if containsAny(text, ["薪金", "工資", "佣金", "獎金",
                              "津貼", "員工收入", "便利店收入",
                              "萬寧收入", "屈臣氏收入"]) {
            return nil
        }
        if isOctopusTopUp(merchant: merchantLower, message: lower) {
            return nil
        }
        let isConvenience = containsAny(
            text, convenienceMerchantKeywords)
        // 便利店繳費：代繳／繳交 + 水電煤電話寬頻，先係家居。
        let utilityNouns = ["電費", "水費", "煤氣費", "水電煤",
                            "水電費", "電話費", "寬頻費",
                            "上網費", "中電", "港燈", "煤氣公司",
                            "水務署"]
        if containsAny(text, utilityNouns),
           containsAny(text, ["代繳", "繳費", "繳交", "交費",
                              "繳付", "交電費", "交水費",
                              "交煤氣費", "交電話費",
                              "交寬頻費"]),
           isConvenience || text.contains("代繳") {
            return .home
        }
        // 買點數卡／遊戲點數：邊度買都係娛樂課金。
        if containsAny(text, ["遊戲點數卡", "遊戲點數",
                              "點數卡", "課金卡",
                              "遊戲儲值卡", "遊戲儲值"]) {
            return .entertainment
        }
        // 藥房配藥／藥妝鏈藥房櫃位：醫療，唔係購物。
        if containsAny(text, ["萬寧藥房", "屈臣氏藥房",
                              "藥房配藥", "藥房買藥",
                              "藥劑師配藥", "處方配藥"])
            || (containsAny(text, pharmacyChainKeywords + ["藥房"])
                && (containsAny(text, ["配藥", "處方藥", "藥費"])
                    // CI355：「萬寧買藥妝」入面嘅「買藥」
                    // 係買藥妝子串，唔係買藥醫療。
                    || (text.contains("買藥")
                        && !text.contains("買藥妝")))) {
            return .medical
        }
        // 藥妝分流：超市買照超市、藥妝鏈買照購物、
        // 裸藥妝／藥妝店先美容。
        if text.contains("藥妝") {
            if containsAny(text, ["百佳", "惠康", "超市", "一田",
                                  "759", "阿信屋", "佳寶", "大生",
                                  "優品360", "wellcome",
                                  "parknshop"]) {
                return .supermarket
            }
            if containsAny(text, pharmacyChainKeywords) {
                return .shopping
            }
            return .beauty
        }
        // 無空格／俗稱便利店寫法（商戶表以外嗰啲）。
        if containsAny(merchantLower,
                       ["7仔", "circlek", "ok便利店", "van go"]) {
            return .convenience
        }
        return nil
    }

    // Round63：香港生活服務按性質分，唔開新分類——
    // 洗衣店／乾洗／自助洗衣／熨衫同家居小維修（鎖匠
    // 開鎖配匙、爆水喉通馬桶、洗冷氣冷氣滴水）歸家居
    // 水電（同家居維修／家居清潔一致）；寄件快遞郵寄
    // （快遞費／寄件費／郵局寄包裹／香港郵政／順豐寄件）
    // 歸雜費（同順豐寄貨 Round32 一致）。以前「洗衣店／
    // 乾洗／快遞費／郵局／鎖匠」全部未知商戶跌其他。
    // 排除：洗衣液洗衣粉（超市）、洗衣機（購物）、
    // 洗衣津貼薪金工資收入（薪金）、酒店洗衣（旅行）、
    // 順豐到付／集運買嘢（購物）、郵輪（旅行）、
    // 汽車開鎖（交通）、便利店代繳（Round62 家居）。
    private static let laundryKeywords = [
        "洗衣店", "洗衣服務", "自助洗衣", "乾洗店",
        "乾洗費", "乾洗", "洗衫費", "熨衫", "燙衫",
        "laundry service", "dry clean"
    ]
    private static let courierKeywords = [
        "快遞費", "速遞費", "寄件費", "寄包裹",
        "郵寄費", "郵費", "郵局寄", "香港郵政",
        "hongkong post", "順豐寄件", "sf寄件",
        "dhl寄件", "寄快遞", "快遞寄件", "郵票"
    ]
    private static let homeRepairKeywords = [
        "鎖匠", "開鎖費", "換鎖費", "換門鎖",
        "配鎖匙", "配匙", "爆水喉", "水喉匠",
        "通馬桶", "馬桶維修", "通渠費", "洗冷氣",
        "冷氣滴水", "水電維修", "電工維修"
    ]
    private static func lifeServiceCategory(
        merchantLower: String, in lower: String
    ) -> ExpenseCategory? {
        let text = merchantLower + " " + lower
        if containsAny(text, ["薪金", "工資", "佣金", "獎金",
                              "津貼", "員工收入", "快遞員收入",
                              "洗衣液", "洗衣粉", "洗衣珠",
                              "洗衣機", "酒店", "郵輪",
                              "順豐到付", "到付", "集運",
                              "汽車開鎖", "車門開鎖",
                              "寵物", "醫院", "診所",
                              "代繳"]) {
            return nil
        }
        if containsAny(text, laundryKeywords)
            || containsAny(text, homeRepairKeywords) {
            return .home
        }
        if containsAny(text, courierKeywords) {
            return .misc
        }
        return nil
    }

    // Round64：香港街坊維修小服務按性質分，唔開新
    // 分類——修鞋補鞋改衫改褲車邊裁縫歸服飾（同買
    // 衫鞋襪一致）；修錶換錶帶手機爆mon電腦維修歸
    // 購物（同手錶手機電腦一致）；曬相沖曬證件相過
    // 膠歸雜費；電器雪櫃維修清潔公司地氈窗簾清洗歸
    // 家居水電（同家居維修清潔一致）。以前全部未知
    // 商戶跌其他。排除：津貼薪金工資收入（薪金）、
    // 婚紗婚禮（社交）、校服校鞋（教育）、寵物醫院
    // 診所照舊。
    private static let clothingRepairKeywords = [
        "修鞋", "補鞋", "鞋匠", "改衫", "改褲",
        "車褲腳", "車邊", "改衣", "裁縫", "修補衣服"
    ]
    private static let gadgetRepairKeywords = [
        "修錶", "換錶帶", "換錶電池", "手機維修",
        "爆mon", "換mon", "電腦維修", "平板維修"
    ]
    private static let photoServiceKeywords = [
        "曬相", "沖曬", "證件相", "過膠"
    ]
    private static let homeServiceKeywords = [
        "電器維修", "雪櫃維修", "清潔公司",
        "地氈清洗", "窗簾清洗"
    ]
    private static func dailyRepairCategory(
        merchantLower: String, in lower: String
    ) -> ExpenseCategory? {
        let text = merchantLower + " " + lower
        if containsAny(text, ["薪金", "工資", "佣金", "獎金",
                              "津貼", "員工收入", "婚紗",
                              "婚禮", "校服", "校鞋",
                              "寵物", "醫院", "診所"]) {
            return nil
        }
        if containsAny(text, clothingRepairKeywords) {
            return .clothing
        }
        if containsAny(text, gadgetRepairKeywords) {
            return .shopping
        }
        if containsAny(text, homeServiceKeywords) {
            return .home
        }
        if containsAny(text, photoServiceKeywords) {
            return .misc
        }
        return nil
    }

    private static func classify(merchant: String, messageLower: String) -> ExpenseCategory {
        let merchantLower = merchant.lowercased()
        // CI355：八達通增值分類係交通，唔俾電子錢包
        // 預檢判做其他（isOctopusTopUp 已排除回贈／
        // 津貼／手續費，嗰啲照跟原本性質）。
        if isOctopusTopUp(merchant: merchant, message: messageLower) {
            return .transport
        }
        // Round64：街坊維修小服務先按性質分（修鞋改
        // 衫服飾、維修購物、曬相雜費、電器清潔家居）。
        if let repairCat = dailyRepairCategory(
            merchantLower: merchantLower, in: messageLower) {
            return repairCat
        }
        // Round63：生活服務先按性質分（洗衣／家居
        // 維修家居、寄件快遞雜費；便利店寄件唔跌
        // 便利店，代繳已喺 lifeService 排除）。
        if let lifeCat = lifeServiceCategory(
            merchantLower: merchantLower, in: messageLower) {
            return lifeCat
        }
        // Round62：便利店／藥妝複合交易先按性質分
        // （代繳家居、點數卡娛樂、藥房配藥醫療、
        // 藥妝按渠道分超市／購物／美容）。
        if let convenienceCat = conveniencePharmacyCategory(
            merchantLower: merchantLower, in: messageLower) {
            return convenienceCat
        }
        // Round36：外傭預檢——外傭膳食津貼（津貼薪金）、
        // 外傭月薪長期服務金（薪金）、外傭簽證費（移民
        // 雜費）、外傭驗身費（醫療）一律家居水電，中介費
        // 退款入賬唔會變薪金，排喺津貼判斷之前。零售商戶
        // 優先同捐款／陪月／照顧者津貼排除喺
        // domesticHelperKind。
        if domesticHelperKind(in: merchantLower + " " + messageLower,
                              merchantLower: merchantLower) != nil {
            return .home
        }
        // Round37：學校預檢——學校債券（債券投資其他）、
        // 學童牙科（牙科醫療）、學校保險（保險家居）、
        // 學校按金（按金搬屋家居）一律教育，學生津貼／
        // 持續進修基金資助一律薪金，排喺津貼判斷同投資
        // 預檢之前。零售商戶優先同捐款／飯堂／補習收入
        // 排除喺 schoolKind；學校收到雜費入賬照歸教育。
        if let school = schoolKind(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower,
            allowSupplierIncome: true) {
            return school == .allowance ? .salary : .education
        }
        // Round37：學校／教師薪金係教師收入歸薪金，唔俾
        // 商戶表「學校」教育字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       schoolSalaryKeywords) {
            return .salary
        }
        // Round38：喪禮預檢——墓地管理費（管理費家居）、
        // 靈位年費（年費訂閱）、喪宴（酒樓餐飲）、喪禮
        // 訂金（訂金雜費）一律社交，殮葬費津貼一律薪
        // 金，排喺津貼判斷同投資預檢之前。零售商戶優先
        // 同捐款／寵物火化／人壽保險排除喺 funeralKind；
        // 殯儀館收到殯儀費入賬照歸社交。
        if let funeral = funeralKind(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower,
            allowSupplierIncome: true) {
            return funeral == .allowance ? .salary : .social
        }
        // Round38：殯儀館薪金／恩恤金係收入歸薪金，唔
        // 俾商戶表「殯儀」社交字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       funeralSalaryKeywords) {
            return .salary
        }
        // Round39：法律預檢——法律顧問費（顧問費薪金／雜
        // 費）、律師會年費（年費訂閱）、法庭罰款一律其
        // 他，賠償金／和解金入賬唔會變薪金，排喺津貼判
        // 斷同投資預檢之前。零售商戶優先同買樓／移民／
        // 證婚／公證／定額罰款排除喺 legalKind；律師樓
        // 收到律師費入賬照歸其他。
        if legalKind(in: merchantLower + " " + messageLower,
                     merchantLower: merchantLower,
                     allowSupplierIncome: true) != nil {
            return .other
        }
        // Round39：律師薪金／法律顧問收入係收入歸薪金，
        // 唔俾商戶表「律師」其他字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       legalSalaryKeywords) {
            return .salary
        }
        // Round40：保險預檢——醫療危疾自願醫保（保險公
        // 司商戶名家居）、保單派息（派息投資其他）、車
        // 保寵物學生按性質分，賠償／退款入賬唔會變薪
        // 金，排喺津貼判斷同投資預檢之前。零售商戶優先
        // 同強積金／投資／課程／津貼排除喺
        // insuranceKind；保險公司收到保費入賬照跟性質。
        if let insuranceCat = insuranceCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return insuranceCat
        }
        // Round40：保險代理佣金／保險公司薪金係收入歸
        // 薪金，唔俾商戶表「保險」家居字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       insuranceSalaryKeywords) {
            return .salary
        }
        // Round41：健身預檢——瑜伽墊（瑜伽娛樂）、教練課
        // 程（課程教育）、運動治療（醫療）按性質分，退
        // 款入賬唔會變薪金，排喺津貼判斷同投資預檢之
        // 前。零售商戶優先同兒童班／保險／津貼排除喺
        // fitnessKind；健身中心收到月費入賬照歸娛樂。
        if let fitnessCat = fitnessCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return fitnessCat
        }
        // Round41：健身教練收入／健身津貼係收入歸薪金，
        // 唔俾商戶表「健身中心」娛樂字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       fitnessSalaryKeywords) {
            return .salary
        }
        // Round42：興趣預檢——鋼琴（樂器購物）、導師課
        // 程（課程教育）、咖啡拉花堂（咖啡餐飲）按性質
        // 分，退款入賬唔會變薪金，排喺津貼判斷同投資預
        // 檢之前。零售商戶優先同兒童班／婚禮攝影／手作
        // 副業排除喺 hobbyKind；工作坊收到堂費入賬照歸
        // 娛樂。
        if let hobbyCat = hobbyCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return hobbyCat
        }
        // Round42：興趣導師收入／興趣津貼係收入歸薪
        // 金，唔俾商戶表「工作坊」娛樂字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       hobbySalaryKeywords) {
            return .salary
        }
        // Round43：餐飲預檢——買餸食材（超市）、廚具咖
        // 啡豆（購物）、烹飪班（教育）、壽宴（社交）、
        // 餐廳入貨（雜費）按性質分，退款入賬唔會變薪
        // 金，排喺津貼判斷同投資預檢之前。零售商戶優先
        // 同婚宴學校外傭寵物工作坊排除喺 diningKind；
        // 餐廳收到餐費入賬照歸餐飲。
        if let diningCat = diningCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return diningCat
        }
        // Round43：廚師收入／餐飲津貼係收入歸薪金，唔
        // 俾商戶表「餐廳／餐飲」餐飲字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       diningSalaryKeywords) {
            return .salary
        }
        // Round44：買餸預檢——超市入貨街市檔租（雜費）
        // 按性質分，退款入賬唔會變薪金，排喺津貼判斷同
        // 投資預檢之前。零售商戶優先同餐飲便利店寵物營
        // 養奶粉生果金外傭學校排除喺 groceryKind；檔
        // 主收到買餸錢入賬照歸超市。
        if let groceryCat = groceryCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return groceryCat
        }
        // Round44：超市收入／買餸津貼係收入歸薪金，唔
        // 俾商戶表「超市／街市」超市字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       grocerySalaryKeywords) {
            return .salary
        }
        // Round45：交通預檢——的士車租小巴租金（雜費）
        // 按性質分，退款入賬唔會變薪金，排喺津貼判斷同
        // 投資預檢之前。零售商戶優先同婚車校巴外傭寵物
        // 機票排除喺 transportKind；營運商收到車費入賬
        // 照歸交通。
        if let transportCat = transportCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return transportCat
        }
        // Round45：交通補貼／司機收入係收入歸薪金，唔
        // 俾商戶表「港鐵／巴士」交通字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       transportSalaryKeywords) {
            return .salary
        }
        // Round46：水電煤寬頻電話預檢——商舖水電電訊
        // 公司租金人工（雜費）按性質分，退款入賬唔會
        // 變薪金，排喺津貼判斷同投資預檢之前。零售商
        // 戶優先同充電上網費津貼外傭裝修排除喺
        // utilitiesKind；供應商收到電費入賬照歸家居
        // 水電。
        if let utilitiesCat = utilitiesCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return utilitiesCat
        }
        // Round46：電費補貼／員工薪金係收入歸薪金，唔
        // 俾商戶表「中電／電費」家居字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       utilitiesSalaryKeywords) {
            return .salary
        }
        // Round47：購物預檢——零售租金人工（雜費）、買
        // 衫手袋（服飾）、化妝品香水（美容）按性質
        // 分，退款入賬唔會變薪金，排喺津貼判斷同投資
        // 預檢之前。零售商戶優先同餐飲買餸交通水電健
        // 身醫療育兒裝修排除喺 shoppingKind；商戶收到
        // 購物入賬照跟性質。
        if let shoppingCat = shoppingCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return shoppingCat
        }
        // Round47：購物津貼／售貨員薪金係收入歸薪金，
        // 唔俾商戶表「崇光／購物」購物字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       shoppingSalaryKeywords) {
            return .salary
        }
        // Round48：娛樂預檢——串流訂閱（訂閱）、周
        // 邊紀念品（購物）、娛樂場所租金人工（雜
        // 費）按性質分，退款中獎入賬唔會變薪金，排
        // 喺津貼判斷同投資預檢之前。零售商戶優先同
        // 餐飲買餸交通水電健身興趣醫療育兒學校排除
        // 喺 entertainmentKind；場館收到門票入賬照
        // 跟性質。
        if let entertainmentCat = entertainmentCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return entertainmentCat
        }
        // Round48：娛樂津貼／售票員薪金係收入歸薪
        // 金，唔俾商戶表「戲院／娛樂」字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       entertainmentSalaryKeywords) {
            return .salary
        }
        // Round49：美容預檢——美容院髮廊租金人工
        // （雜費）按性質分，退款回贈入賬唔會變薪
        // 金，排喺津貼判斷同投資預檢之前。零售商
        // 戶優先同寵物汽車婚禮喪禮醫療學校排除喺
        // beautyKind；美容院收到療程入賬照跟性質。
        if let beautyCat = beautyCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return beautyCat
        }
        // Round49：美容津貼／美容師薪金係收入歸薪
        // 金，唔俾商戶表「美容／剪髮」字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       beautySalaryKeywords) {
            return .salary
        }
        // Round49：美容／化妝課程培訓班係教育，唔
        // 俾商戶表「美容／化妝」字眼搶做美容支出
        // （beautyKind 已排除課程／班，呢度拗返教
        // 育）。
        if containsAny(merchantLower + " " + messageLower,
                       ["美容課程", "化妝課程", "美甲課程",
                        "髮型課程", "剪髮課程", "醫美課程",
                        "美容師課程", "髮型師課程",
                        "化妝師課程", "美容培訓",
                        "化妝培訓", "美容學校", "化妝學校",
                        "化妝班", "美容班", "美甲班",
                        "髮型班"]) {
            return .education
        }
        // Round50：醫療預檢——診所醫院藥房租金人
        // 工（雜費）按性質分，退款回贈入賬唔會變薪
        // 金，排喺津貼判斷同投資預檢之前。零售商戶
        // 優先同寵物保險學校外傭育兒美容排除喺
        // medicalKind；診所收到診金入賬照跟性質。
        if let medicalCat = medicalCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return medicalCat
        }
        // Round50：醫療津貼／醫生護士薪金係收入歸
        // 薪金，唔俾商戶表「醫院／診所」字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       medicalSalaryKeywords) {
            return .salary
        }
        // Round50：醫療／護理／急救課程培訓班係教
        // 育，唔俾商戶表「醫療／護理」字眼搶做醫療
        // 支出（medicalKind 已排除課程／班，呢度
        // 拗返教育）。
        if containsAny(merchantLower + " " + messageLower,
                       ["醫療課程", "護理課程", "醫學課程",
                        "急救課程", "急救班", "牙科課程",
                        "中醫課程", "物理治療課程",
                        "護士課程", "醫生課程",
                        "醫療培訓", "護理培訓",
                        "醫療學校", "護理學校",
                        "護士學校", "醫學院"]) {
            return .education
        }
        // Round51：寵物預檢——寵物咖啡店（咖啡餐
        // 飲）、寵物保險（保險雜費）、寵物移民（移
        // 民雜費）按性質分，退款回贈入賬唔會變薪
        // 金，排喺津貼判斷同投資預檢之前。零售商戶
        // 優先同保險學校外傭移民排除喺 petKind；寵
        // 物店收到貓糧入賬照歸雜費。
        if let petCat = petCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return petCat
        }
        // Round51：寵物津貼／獸醫薪金係收入歸薪
        // 金，唔俾商戶表「寵物／獸醫」字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       petSalaryKeywords) {
            return .salary
        }
        // Round51：寵物美容／獸醫課程培訓班係教
        // 育，唔俾商戶表「寵物」字眼搶做雜費支出
        // （petKind 已排除課程／班，呢度拗返教
        // 育）。寵物學校照舊雜費，唔入呢度。
        if containsAny(merchantLower + " " + messageLower,
                       ["寵物美容課程", "寵物護理課程",
                        "獸醫課程", "寵物訓練課程",
                        "寵物美容培訓", "寵物美容班",
                        "獸醫培訓"]) {
            return .education
        }
        // Round52：社交媒體／社交平台訂閱係訂閱，
        // 唔俾商戶表裸「社交」搶做社交開支
        // （socialKind 已排除，呢度拗返訂閱）。
        if containsAny(merchantLower + " " + messageLower,
                       ["社交媒體訂閱", "社交平台訂閱"]) {
            return .subscription
        }
        // Round52：社交預檢——酒樓團年飯（酒樓餐
        // 飲）、派對場地租金（雜費）按性質分，收利
        // 是退款入賬唔會變薪金，排喺津貼判斷同投資
        // 預檢之前。零售商戶優先同婚禮喪禮外傭校友
        // 會排除喺 socialKind；場地收到聚會費入賬
        // 照歸社交。
        if let socialCat = socialCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return socialCat
        }
        // Round52：社交津貼／開工利是係收入歸薪
        // 金，唔俾商戶表「利是／社交」字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       socialSalaryKeywords) {
            return .salary
        }
        // Round53：學習平台／網課訂閱係訂閱，唔俾
        // 商戶表教育平台名搶做教育開支
        // （educationKind 已排除訂閱，呢度拗返訂
        // 閱）。
        if containsAny(merchantLower + " " + messageLower,
                       ["學習平台訂閱", "網課訂閱",
                        "課程訂閱", "duolingo訂閱",
                        "udemy訂閱", "coursera訂閱"]) {
            return .subscription
        }
        // Round53：教育預檢——網課培訓進修教材（未
        // 知商戶其他）、培訓中心租金（雜費）按性質
        // 分，課程退款入賬唔會變薪金，排喺津貼判斷
        // 同投資預檢之前。零售商戶優先同學校工作坊
        // 外傭託嬰捐款排除喺 educationKind；培訓中
        // 心收到課程費入賬照歸教育。
        if let educationCat = educationCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return educationCat
        }
        // Round53：教育津貼／講師收入係收入歸薪
        // 金，唔俾商戶表「教育／課程」字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       educationSalaryKeywords) {
            return .salary
        }
        // Round54：旅行預檢——機票酒店旅行團（未
        // 知商戶其他）、旅行社租金出差（雜費）按性
        // 質分，機票酒店退款入賬唔會變薪金，排喺津
        // 貼判斷同投資預檢之前。零售商戶優先同旅遊
        // 保險學校旅行蜜月寵物酒店排除喺
        // travelKind；酒店旅行社收到訂房費入賬照
        // 跟性質。
        if let travelCat = travelCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return travelCat
        }
        // Round54：旅遊出差津貼／導遊收入係收入歸
        // 薪金，唔俾商戶表「旅行／酒店」字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       travelSalaryKeywords) {
            return .salary
        }
        // Round55：訂閱預檢——訂閱費 Netflix
        // iCloud（未知商戶其他）、訂閱平台租金（雜
        // 費）按性質分，訂閱退款入賬唔會變薪金，排
        // 喺津貼判斷同投資預檢之前。零售商戶優先同
        // 健身會籍寬頻電話超市會員月捐認購排除喺
        // subscriptionKind；平台收到訂閱費入賬照歸
        // 訂閱。
        if let subscriptionCat = subscriptionCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return subscriptionCat
        }
        // Round55：訂閱津貼／平台工資係收入歸薪
        // 金，唔俾商戶表「訂閱／Netflix」字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       subscriptionSalaryKeywords) {
            return .salary
        }
        // Round56：租金預檢——租金交租公屋劏房（未
        // 知商戶其他）、寫字樓租金（雜費）按性質分，
        // 租金退款收租入賬唔會變薪金，排喺津貼判斷同
        // 投資預檢之前。零售商戶優先同供樓按金車位宿
        // 舍場地商用租金排除喺 rentKind；業主收到租
        // 金入賬照歸家居。
        if let rentCat = rentCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return rentCat
        }
        // Round56：租金津貼／地產代理工資係收入歸薪
        // 金，唔俾商戶表「租金」字眼搶走。
        if containsAny(merchantLower + " " + messageLower,
                       rentSalaryKeywords) {
            return .salary
        }
        // Round58 sweep 修 Round57：薪金／花紅回贈係
        // 銀行俾嘅現金回贈（跟現金回贈歸其他），唔係
        // 僱主出糧，唔好俾薪金預檢搶做薪金分類；方
        // 向照舊收入（salaryKind 判收入）。人工成本
        // ／招聘費回贈係支出退回，照跟雜費，唔入呢度。
        if containsAny(merchantLower + " " + messageLower,
                       ["薪金回贈", "花紅回贈", "工資回贈",
                        "出糧回贈", "月薪回贈", "雙糧回贈",
                        "獎金回贈", "薪金戶口回贈",
                        "出糧戶口回贈"]) {
            return .other
        }
        // Round57：薪金預檢——日薪三糧勤工獎職津離
        // 職補償（未知商戶其他）、人工成本招聘費（雜
        // 費）按性質分，排喺津貼判斷同投資預檢之前。
        // 零售商戶優先同強積金薪俸稅外傭人工證券地產
        // 佣金薪金貸款排除喺 salaryKind；糧單扣除強
        // 積金嗰陣唔入呢度，照舊跟全文薪金規則。
        if let salaryCat = salaryCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return salaryCat
        }
        // Round58：信用卡預檢——年費（年費訂閱）、財
        // 務費用利息（利息收入）、現金回贈（回贈商
        // 戶）、預借現金（現金購物）一律其他，排喺津
        // 貼判斷同投資預檢之前。零售商戶簽帳回贈排
        // 除喺 creditCardKind，照跟商戶表。
        if creditCardCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) != nil {
            return .other
        }
        // Round59：銀行預檢——戶口月費（訂閱月費）、
        // 低結餘費（結餘）、利息收入（薪金利息）、銀
        // 行回贈（回贈商戶）、入票一律其他，排喺津貼
        // 判斷同投資預檢之前。
        if bankFeesCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) != nil {
            return .other
        }
        // Round60：電子錢包預檢——增值提現朋友轉帳／消
        // 費券錢包回贈一律其他；錢包付款零售商戶排除。
        if eWalletCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) != nil {
            return .other
        }
        // Round54：國泰君安係證券商唔係國泰航空，唔
        // 俾商戶表「國泰」搶做交通。
        if merchantLower.contains("國泰君安") {
            return .other
        }
        // Round15：津貼係僱主俾嘅收入（交通／醫療／房屋津貼），唔好俾
        // 商戶表嘅交通／醫療／家居關鍵字搶走變支出分類。
        if merchantLower.contains("津貼") || merchantLower.contains("allowance") {
            return .salary
        }
        // Round24：投資預檢——股息／證券佣金／買賣股票／定期
        // 存款一律歸「其他」（唔開新分類，同強積金／稅務一致），
        // 唔俾「佣金」薪金、「管理費／印花稅」家居、「平台服務費」
        // 雜費搶走。商戶名優先：已知零售商戶（惠康訊息順便提
        // 股票）唔入呢度，照跟商戶表；按揭證券／維修基金冇
        // 投資複合詞，唔會中呢度。
        // 訂閱商戶優先過投資預檢：Netflix／Spotify 等已知訂閱
        // 商戶唔俾全文投資字眼搶走（netflix 本身含 etf 子串，
        // 以前 Wallet Netflix US$19.99 跌做「其他」）；但明確
        // 投資交易（買入股票／股息／證券佣金等 investmentKind
        // 中到）照歸「其他」，買 Netflix 股票唔係訂閱。
        let subscriptionMerchantKeywords = merchantCategoryTable
            .first { $0.0 == .subscription }?.1 ?? []
        let isSubscriptionMerchant = containsAny(
            merchantLower, subscriptionMerchantKeywords)
        let hasExplicitInvestmentKind = investmentKind(
            in: merchantLower + " " + messageLower) != nil
        let merchantIsInvestmentOrUnknown = merchant == unknownMerchant
            || containsInvestmentCategoryKeyword(in: merchantLower)
            // CI355：基金訂閱／Netflix股票商戶本身係投資
            // 性質，唔俾訂閱商戶表搶走（股票書／課程除外）。
            || containsAny(merchantLower, ["基金訂閱"])
            || (merchantLower.contains("股票")
                && !merchantLower.contains(" 股票"))
            || containsAny(merchantLower, paymentMethodWords)
        if merchantIsInvestmentOrUnknown,
           hasExplicitInvestmentKind || !isSubscriptionMerchant
               || containsAny(merchantLower + " " + messageLower,
                              ["基金訂閱"])
               || (merchantLower.contains("股票")
                   && !merchantLower.contains(" 股票")),
           !containsAny(merchantLower + " " + messageLower,
                        ["股票書", "股票課程", "股票雜誌",
                         "炒股課程", "炒股講座"]),
           containsInvestmentCategoryKeyword(
               in: merchantLower + " " + messageLower) {
            return .other
        }
        // Round25：婚禮預檢——婚宴訂金（酒樓商戶名餐飲、訂金
        // 雜費）、婚禮攝影費（雜費）、新娘化妝（美容）、婚車
        // （交通）一律歸社交，排喺自由工作預檢之前，訂金退款
        // 入賬唔會變薪金。零售商戶優先同週年紀念／供應商
        // 收入排除喺 weddingKind 入面處理。
        if weddingKind(in: merchantLower + " " + messageLower,
                       merchantLower: merchantLower) != nil {
            return .social
        }
        // Round26：育兒預檢——百日宴（酒樓商戶名餐飲）、
        // 嬰兒醫療保險（保險商戶名家居）、月子中心訂金
        // （訂金雜費）按性質分類，排喺自由工作預檢之前，
        // 訂金退款入賬唔會變薪金。零售商戶優先同供應商
        // 收入排除喺 babyKind 入面處理。
        if let babyCat = babyCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return babyCat
        }
        // Round27：裝修預檢——室內設計費（設計費雜費）、
        // 裝修訂金尾款（訂金雜費）、油漆工程（油漆材料
        // 購物）按性質分類，排喺自由工作預檢之前，訂金
        // 退款入賬唔會變薪金。零售商戶優先同供應商收入
        // 排除喺 renovationKind 入面處理。
        if let renovationCat = renovationCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return renovationCat
        }
        // Round28：退休預檢——年金保費（保費家居）、安老
        // 按揭月入（按揭家居）、退休歡送宴（酒樓餐飲）按
        // 性質分類，排喺自由工作預檢之前，保費退款入賬
        // 唔會變薪金。零售商戶優先同供應商收入排除喺
        // retirementKind 入面處理。
        if let retirementCat = retirementCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return retirementCat
        }
        // Round29：緊急基金預檢——「基金」投資預檢上面行先
        // 只認投資複合詞，緊急基金唔中；援助金（薪金）／
        // 捐款（雜費）排喺自由工作預檢之前，唔俾搶走。
        // 零售商戶優先同緊急維修／醫療排除喺
        // emergencyFundKind 入面處理。
        if let emergencyCat = emergencyFundCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return emergencyCat
        }
        // Round30：債務預檢——財務費用／循環利息（利息
        // 收入字眼）、稅務貸款還款（稅務字眼）、學生貸款
        // 還款（教育）按性質分類，排喺自由工作預檢之前。
        // 零售商戶優先同按揭／裝修／車貸排除喺 debtKind
        // 入面處理。
        if let debtCat = debtCategory(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return debtCat
        }
        // Round35：護老預檢——院舍按金（按金搬屋家居）、
        // 東華三院院舍月費（機構名慈善雜費）、扶手安裝
        // （裝修家居）一律醫療，院舍按金退回入賬唔會變
        // 薪金，排喺慈善／搬屋預檢之前。零售商戶優先同
        // 津貼／捐款／外傭排除喺 elderlyCareKind。
        if containsAny(merchantLower + " " + messageLower,
                       ["照顧者津貼", "護老者津貼",
                        "長者照顧津貼", "carer allowance"]) {
            return .salary
        }
        if elderlyCareKind(in: merchantLower + " " + messageLower,
                           merchantLower: merchantLower) != nil {
            return .medical
        }
        // Round31：慈善預檢——機構名入面嘅醫院／學校／
        // 基金字眼唔可以搶分類，捐款一律雜費，排喺自由
        // 工作預檢之前，捐款退款入賬唔會變薪金。零售商戶
        // 優先同機構醫療／學費排除喺 charityKind 處理。
        if charityKind(in: merchantLower + " " + messageLower,
                       merchantLower: merchantLower) != nil {
            return .misc
        }
        // Round32：副業預檢——補習收入（教育）、寵物托管
        // 收入（雜費）、YouTube 廣告收益（訂閱）、出租相機
        // 收入（購物）一律薪金，入貨檔租一律雜費，排喺
        // 自由工作預檢之前，入貨退款入賬唔會變薪金。零售
        // 商戶優先同義賣／投資排除喺 sideHustleKind 處理。
        if let sideHustle = sideHustleKind(
            in: merchantLower + " " + messageLower,
            merchantLower: merchantLower) {
            return sideHustle == .income ? .salary : .misc
        }
        // Round33：搬屋預檢——棄置傢俬（傢俬購物）、寬頻
        // 搬遷（寬頻家居／訂閱）、地產佣金（佣金薪金）一律
        // 家居水電，按金退回入賬唔會變薪金，排喺自由工作
        // 預檢之前。零售商戶優先同津貼排除喺 movingKind。
        if containsAny(merchantLower + " " + messageLower,
                       ["搬屋津貼", "搬遷津貼",
                        "relocation allowance"]) {
            return .salary
        }
        if movingKind(in: merchantLower + " " + messageLower,
                      merchantLower: merchantLower) != nil {
            return .home
        }
        // Round34：移民預檢——移民體檢（體檢醫療）、移民
        // 顧問費（顧問費薪金）、移民保險（保險家居）一律
        // 雜費，簽證費退款入賬唔會變薪金，排喺自由工作
        // 預檢之前。零售商戶優先同津貼／雅思排除喺
        // immigrationKind。
        if containsAny(merchantLower + " " + messageLower,
                       ["移民津貼", "簽證津貼"]) {
            return .salary
        }
        if immigrationKind(in: merchantLower + " " + messageLower,
                           merchantLower: merchantLower) != nil {
            return .misc
        }
        // Round21：自由工作收入預檢——外賣平台車手收入／Uber 司機
        // 收入／設計費入賬，商戶名本身係餐飲／交通／雜費關鍵字，
        // 唔預檢就會俾商戶表搶走。要有收入字眼先拗，付款請人
        // 做嘢照舊雜費；退款唔拗，跟返開支分類。
        let haystackAll = merchantLower + " " + messageLower
        let hasIncomeWording = containsAny(haystackAll, [
            "入賬", "入帳", "收到", "收款", "收入", "存入", "結算",
            "credited", "received", "payout"
        ])
        if hasIncomeWording,
           containsAny(haystackAll, freelancerIncomeKeywords + freelancerFeeKeywords),
           !containsAny(haystackAll, ["退款", "refund"]) {
            return .salary
        }
        // Round21：營運開支預檢——平台抽佣訊息商戶係外賣平台嗰陣
        // 歸雜費唔歸餐飲。商戶名優先：已知零售商戶（惠康買包裝
        // 物料）唔入呢度，照跟商戶表。
        let merchantIsGigOrPlatform = merchant == unknownMerchant
            || containsAny(merchantLower, gigBusinessExpenseKeywords)
            || containsAny(merchantLower, foodDeliveryMerchantKeywords)
            || containsAny(merchantLower, paymentMethodWords)
        if !hasIncomeWording, merchantIsGigOrPlatform,
           containsAny(haystackAll, gigBusinessExpenseKeywords) {
            return .misc
        }
        // Round22：養車開支預檢——商戶係保險公司／中電／運輸署
        // 嗰陣，商戶表會先中家居「保險／中電」，全文嘅車保／電動車
        // 充電要拗返做交通。商戶名優先：已知零售商戶（惠康買嘢
        // 順便提停車場）唔入呢度，照跟商戶表。
        let merchantIsCarOrUnknown = merchant == unknownMerchant
            || containsAny(merchantLower, carExpenseKeywords)
            || containsAny(merchantLower, ["保險", "運輸署", "中電", "港燈",
                                           "clp", "hk electric", "hong kong electric"])
            || containsAny(merchantLower, paymentMethodWords)
        if merchantIsCarOrUnknown,
           containsAny(haystackAll, carExpenseKeywords) {
            return .transport
        }
        // Round23：業主開支預檢——商戶係保險公司／物業管理公司／
        // 律師樓／地產代理嗰陣，全文嘅火險／按揭保險／管理費／
        // 買樓律師費／地產佣金要歸家居水電。車保預檢喺上面行先，
        // 汽車保險唔俾呢度搶走；商戶名優先：已知零售商戶（惠康
        // 買清潔用品順便提家居清潔）唔入呢度，照跟商戶表。
        let merchantIsHomeOrUnknown = merchant == unknownMerchant
            || containsAny(merchantLower, homeownerExpenseKeywords)
            || containsAny(merchantLower, ["保險", "物業管理", "差餉",
                                           "地政", "律師", "地產代理",
                                           "property management"])
            || containsAny(merchantLower, paymentMethodWords)
        if merchantIsHomeOrUnknown,
           containsAny(haystackAll, homeownerExpenseKeywords) {
            return .home
        }
        // GH343：副業課程／副業書歸教育，要喺商戶表
        // 之前判——parse 抽到商戶名「副業」，商戶表
        // 裸「副業」係薪金，行先過下面 Round33 guard
        // 就會歸薪金（salaryKind 已排除課程，唔再歸
        // 雜費）。只限商戶本身係副業／未知商戶嗰陣
        // 拗，零售商戶（惠康買副業書超市、誠品教育）
        // 照跟商戶表；明講收入（教課程收錢）唔入。
        if containsAny(merchantLower + " " + messageLower,
                       ["副業課程", "副業書"]),
           !containsAny(messageLower, ["收入", "收益"]),
           merchant == unknownMerchant
               || containsAny(merchantLower,
                              ["副業課程", "副業書", "副業"]) {
            return .education
        }
        // (a) 先用商戶名對商戶表判斷，淨係睇商戶名。
        for (category, keywords) in merchantCategoryTable where containsAny(merchantLower, keywords) {
            return category
        }
        // (c) 商戶係「未知商戶」（或者商戶名本身就係付款方式，例如「八達通」）
        // 而且訊息提到八達通／Octopus，就預設交通，等用戶喺待確認改，
        // 改過一次會記入商戶規則。
        let merchantIsUnknownOrPayment = merchant == unknownMerchant
            || containsAny(merchantLower, paymentMethodWords)
        if merchantIsUnknownOrPayment && (messageLower.contains("八達通") || messageLower.contains("octopus")
            || messageLower.contains("樂悠咭") || messageLower.contains("joyyou")) {
            return .transport
        }
        // Round33 compile sweep 修 Round32：副業課程／副業書
        // 歸教育。商戶表行先（誠品教育／惠康超市照舊），
        // 呢度擋住全文薪金規則入面嘅裸「副業」搶走分類；
        // 明講收入（教課程收錢）唔入呢度。
        if containsAny(messageLower, ["副業課程", "副業書"]),
           !containsAny(messageLower, ["收入", "收益"]) {
            return .education
        }
        // (b) 商戶表搵唔到，先用返原本全文規則，但 haystack 要剔走付款方式字。
        var haystack = (merchant + " " + messageLower).lowercased()
        for word in paymentMethodWords {
            // GH326：剝 payme 要字界，唔好將 payment 剝剩「 nt」。
            haystack = word == "payme"
                ? haystack.replacingOccurrences(
                    of: "(?<![a-z])payme(?![a-z])", with: " ",
                    options: .regularExpression)
                : haystack.replacingOccurrences(of: word, with: " ")
        }
        // 次序重要：超市／交通要喺購物之前判斷。
        // Round33 compile-time：closure-append 形式（語意同原本
        // `a + b + c` 串連完全一樣，元素／次序不變），避免長串連
        // 表令 type checker solver timeout。加新表請加多行 append。
        let rules: [(ExpenseCategory, [String])] = {
            var v: [(ExpenseCategory, [String])] = []
            v.append((.subscription, {
                var k: [String] = []
                k += ["netflix", "spotify", "youtube premium", "icloud", "訂閱", "月費計劃",
                    "canva", "figma", "notion", "chatgpt", "軟件訂閱", "軟體訂閱"]
                // Round55：訂閱費自動續訂影視音樂雲端軟
                // 件 AI 遊戲報紙雜誌／退款全文鏡像（未知
                // 商戶靠全文分類）；津貼排喺下面薪金，訂
                // 閱津貼靠訂閱預檢先判薪金。
                k += subscriptionExpenseKeywords
                k += subscriptionIncomeKeywords
                return k
            }()))
            // Round36：外傭全文鏡像（未知商戶靠全文分類）；
            // 排喺薪金之前，外傭月薪／膳食津貼唔會變自己
            // 收入，裸膳食津貼冇外傭字眼照歸薪金。
            v.append((.home, domesticHelperCategoryKeywords))
            v.append((.salary, salaryKeywords))
            // Round34：移民全文鏡像（未知商戶靠全文分類）；
            // 津貼排喺上面薪金，移民津貼唔會變雜費支出。
            v.append((.misc, immigrationCategoryKeywords))
            // Round35：護老全文鏡像（未知商戶靠全文分類）；
            // 津貼排喺上面薪金，照顧者津貼唔會變醫療支出，
            // 院舍按金排喺下面搬屋家居之前。
            v.append((.medical, elderlyCareCategoryKeywords))
            // Round21：營運開支全文鏡像（未知商戶靠全文分類）；
            // 收入字眼預檢喺上面，平台結算入賬唔會變雜費支出。
            v.append((.misc, {
                var k: [String] = []
                k += gigBusinessExpenseKeywords
                // Round47：零售租金人工全文鏡像（未知商戶靠
                // 全文分類）。
                k += shoppingBusinessKeywords
                // Round48：娛樂場所租金人工全文鏡像（未
                // 知商戶靠全文分類）。
                k += entertainmentBusinessKeywords
                // Round49：美容院髮廊租金人工全文鏡像
                // （未知商戶靠全文分類）。
                k += beautyBusinessKeywords
                // Round50：診所醫院藥房租金人工全文鏡
                // 像（未知商戶靠全文分類）。
                k += medicalBusinessKeywords
                // Round51：寵物店獸醫診所租金人工商戶名
                // 預設雜費支出（classify 寵物預檢行先按性
                // 質分，呢度係後備）。
                k += petBusinessKeywords
                // Round52：派對聚會場地租金人工全文鏡像
                // （未知商戶靠全文分類）。
                k += socialBusinessKeywords
                // Round53：培訓教育中心租金人工企業培訓
                // 全文鏡像（未知商戶靠全文分類）。
                k += educationBusinessKeywords
                // Round54：旅行社酒店租金人工企業出差
                // 全文鏡像（未知商戶靠全文分類）。
                k += travelBusinessKeywords
                // Round57：人工成本招聘費全文鏡像（未知
                // 商戶靠全文分類）；薪金排喺上面，人工成
                // 本靠薪金預檢先判雜費，唔會變收入。
                k += salaryBusinessKeywords
                // Round55：訂閱平台串流公司租金人工全文
                // 鏡像（未知商戶靠全文分類）。
                k += subscriptionBusinessKeywords
                // Round56：寫字樓商用租金全文鏡像（未知
                // 商戶靠全文分類）。
                k += rentBusinessKeywords
                return k
            }()))
            // Round18：明確寵物字眼排喺超市／交通／餐飲之前——
            // 「貓奶粉」唔係超市奶粉、「pet food」唔係餐飲 food、
            // 「寵物的士」唔係一般交通。裸「寵物」留返下面，唔搶餐廳訊息。
            v.append((.misc, ["寵物美容", "寵物沖涼", "動物醫院", "動物診所", "動物醫療",
                "獸醫", "愛護動物協會", "spca", "veterinary",
                "animal hospital", "animal clinic", "vet clinic",
                "pet grooming", "pet boarding", "pet hotel",
                "pet insurance", "寵物保險", "寵物寄宿", "寵物寄養",
                "寵物酒店", "寵物的士", "pet taxi",
                "貓糧", "狗糧", "貓砂", "貓奶粉", "狗奶粉",
                "寵物食品", "寵物用品", "貓罐頭", "狗罐頭",
                "pet food", "pet shop", "petshop", "q-pets",
                "whiskers n paws", "petkit", "小佩"]))
            // Round19：明確長者照顧字眼排喺超市／餐飲之前——
            // 「成人尿片／營養奶粉」唔係超市、「送飯服務」唔係
            // 餐飲 food、「住院保險」唔係家居一般保險（家居排喺
            // 下面）。津貼排喺上面：照顧者津貼照歸薪金收入。
            v.append((.medical, ["護老院", "安老院", "老人院", "日間護理",
                "長者護理", "陪診", "私家看護", "上門護理",
                "家居照顧", "長者中心", "長者健康", "平安鐘",
                "長者安居", "耆康", "送飯服務", "成人尿片",
                "成人紙尿", "營養奶粉", "營養補充", "安素",
                "加營素", "助聽器", "輪椅", "配眼鏡",
                "老花眼鏡", "住院保險", "危疾保險", "自願醫保",
                "醫療券", "nursing home", "elderly care",
                "hearing aid", "wheelchair"]))
            v.append((.convenience, ["7-eleven", "7-11", "7仔", "circle k", "circlek", "ok便利店", "ok 便利店", "便利店", "vango", "van go"]))
            v.append((.supermarket, {
                var k: [String] = []
                k += ["百佳", "惠康", "超市", "超級市場", "supermarket", "marketplace", "market place", "一田", "aeon", "759", "大生", "city'super", "citysuper", "wellcome", "parknshop", "yata", "donki", "tesco", "街市", "佳寶", "優品360", "華潤萬家", "雜貨", "買餸", "奶粉", "尿片"]
                k += babySupermarketKeywords
                // Round43：買餸餸菜食材全文鏡像（未知商戶靠
                // 全文分類）；餐廳入貨靠餐飲預檢先判雜費。
                k += diningSupermarketKeywords
                // Round44：買餸品牌／食材日用品全文鏡像（未
                // 知商戶靠全文分類）；超市入貨靠買餸預檢先判
                // 雜費，餐飲即食靠餐飲預檢先判餐飲。
                k += groceryBrandKeywords
                k += groceryExpenseKeywords
                return k
            }()))
            v.append((.transport, {
                var k: [String] = []
                k += ["mtr", "港鐵", "八達通", "octopus", "巴士", "九巴", "城巴", "的士", "taxi", "uber", "停車", "泊車", "隧道", "油站", "加油", "petrol", "小巴", "電車", "渡輪", "天星", "kmb", "citybus", "tramways", "star ferry", "hktaxi", "shell", "易通行", "tunnel", "toll", "parking", "lalamove", "gogox", "電單車"]
                // Round22：養車開支全文鏡像（未知商戶靠全文分類）；
                // 排喺餐飲／家居保險之前，車保／汽車美容唔俾搶走。
                k += carExpenseKeywords
                // Round45：日常交通品牌／車費月票全文鏡像
                // （未知商戶靠全文分類）；的士車租靠交通預檢
                // 先判雜費，婚車校巴靠預檢排除跟返社交教育。
                k += transportBrandKeywords
                k += transportExpenseKeywords
                // Round54：機票航班航空公司／退款全文
                // 鏡像（未知商戶靠全文分類）；津貼排喺上
                // 面薪金，旅遊津貼唔會變交通支出。
                k += travelTransportKeywords
                k += travelTransportIncomeKeywords
                return k
            }()))
            v.append((.dining, {
                var k: [String] = []
                k += ["餐廳", "茶餐廳", "酒樓", "麥當勞", "mcdonald", "starbucks", "星巴克", "咖啡", "coffee", "espresso", "cafe", "foodpanda", "food panda", "deliveroo", "keeta", "壽司", "拉麵", "restaurant", "麵包", "bakery", "快餐", "外賣", "kfc", "pizza", "大家樂", "大快活", "美心", "food", "冰室", "冰廳", "燒味", "燒臘", "粉麵", "米線", "雲吞", "車仔麵", "壽司郎", "sushiro", "韓燒", "韓烤", "燒肉", "火鍋", "邊爐", "牛大人", "海底撈", "手搖", "茶飲", "珍珠奶茶", "貢茶", "喜茶", "飯堂", "小食部"]
                // Round43：餐飲品牌／泛稱菜式餐種全文鏡像
                // （未知商戶靠全文分類）；買餸超市排喺上面，
                // 廚具購物靠餐飲預檢先判。
                k += diningBrandKeywords
                k += diningExpenseKeywords
                return k
            }()))
            // 寵物排醫療之前：寵物醫院／獸醫歸雜費（明確字眼已喺上面先判）。
            v.append((.misc, {
                var k: [String] = []
                k += ["寵物", "-pets", " pets", "pets ", "petsorder",
                    "pet store", "pet supplies", "pet care",
                    "逗貓棒", "貓抓板", "貓爬架", "狗尿墊", "豆腐砂",
                    "royal canin", "orijen", "whiskas", "pedigree",
                    "purina", "動物領養"]
                // Round51：寵物品牌／毛孩貓糧獸醫寵物美
                // 容寄宿／退款全文鏡像（未知商戶靠全文分
                // 類）。
                k += petBrandKeywords
                k += petExpenseKeywords
                k += petIncomeKeywords
                return k
            }()))
            v.append((.medical, {
                var k: [String] = []
                k += ["醫院", "診所", "藥房", "醫生", "牙科", "牙醫", "clinic", "hospital", "pharmacy", "醫療", "中醫", "dental", "物理治療", "physio", "physical therapy", "針灸", "中藥", "余仁生", "位元堂", "華潤堂",
                    // Round19：門診覆診／檢查／復康／慢性病用品。
                    "門診", "急症室", "覆診", "住院", "手術", "配藥",
                    "藥物", "驗血", "身體檢查", "健康檢查", "體檢",
                    "磁力共振", "超聲波", "大腸鏡", "胃鏡", "心電圖",
                    "職業治療", "言語治療", "復康", "護理中心",
                    "老人科", "老年科", "假牙", "白內障", "助行器",
                    "血壓計", "血糖試紙", "保健品", "疫苗",
                    "衞生署", "衛生署", "醫管局",
                    "health check", "blood test", "rehabilitation"]
                // Round50：醫療機構／睇醫生診金藥費牙
                // 醫中醫體檢疫苗全文鏡像（未知商戶靠全
                // 文分類）。
                k += medicalBrandKeywords
                k += medicalExpenseKeywords
                k += medicalIncomeKeywords
                return k
            }()))
            // Round20：學生開支全文鏡像（未知商戶靠全文分類）；
            // 津貼／獎學金排喺上面薪金，書簿津貼唔會變教育支出，
            // 學校飯堂／小食部排喺上面餐飲，學生保險排喺家居
            // 一般保險之前。
            v.append((.education, {
                var k: [String] = []
                k += ["學費", "學校", "幼稚園", "補習", "教育", "課程", "大學", "school", "tuition", "kindergarten", "書店", "書局", "誠品", "eslite", "bookstore", "文具", "書簿", "校車", "托兒", "興趣班",
                    "小學", "中學", "幼兒園", "學院", "書院", "專上學院",
                    "職業訓練局", "副學士", "高級文憑", "學士學位",
                    "留位費", "入學申請", "申請入學", "入學註冊",
                    "學分費", "科目費", "實驗費", "學生證", "學生保險",
                    "學童保險", "學生貸款", "學貸",
                    "校服", "體育服", "校呔", "書包", "教科書", "參考書",
                    "練習簿", "作業簿", "功課簿", "默書簿", "生字簿", "書展",
                    "校巴", "保姆車", "學生接送", "午膳費", "膳食費",
                    "課後託管", "學童託管",
                    "功課輔導", "功課班", "補習老師", "私人補習", "溫習班",
                    "操卷班", "呈分試", "升中面試", "面試班",
                    "英語班", "英文班", "數學班", "中文班", "普通話班",
                    "編程班", "音樂班", "鋼琴班", "小提琴班", "游泳班",
                    "畫班", "舞蹈班", "芭蕾舞班", "跆拳道班", "空手道班",
                    "棋藝班", "科學班", "stem班", "電子學習", "網上學習",
                    "考試費", "考試報名", "考評局", "hkeaa", "hkdse",
                    "dse考試", "ielts", "toefl", "雅思", "托福",
                    "tutorial", "tutoring",
                    "課外活動", "校外活動", "交流團", "遊學團", "考察團",
                    "學校旅行", "畢業袍", "畢業相", "畢業禮", "謝師宴",
                    "迎新營", "宿營", "學會費", "學生會費",
                    "學生宿舍", "宿舍費", "宿費", "student hall", "hall fee",
                    "影印費", "列印費", "打印費", "圖書館罰款"]
                // Round37：學校全文鏡像（未知商戶靠全文分類）；
                // 津貼排喺上面薪金，學生津貼唔會變教育支出。
                k += schoolExpenseKeywords
                k += schoolRefundKeywords
                // Round43：烹飪班廚藝課程全文鏡像（未知商戶
                // 靠全文分類）。
                k += diningEducationKeywords
                // Round53：教育開支網課培訓進修教材講座／
                // 退款全文鏡像（未知商戶靠全文分類）；津貼
                // 排喺上面薪金，教育津貼唔會變教育支出。
                k += educationExpenseKeywords
                k += educationIncomeKeywords
                return k
            }()))
            // 傢俬／IKEA 歸購物（同商戶表一致），家居保險等仍歸家居水電。
            // Round23：業主開支全文鏡像（未知商戶靠全文分類）。
            v.append((.home, {
                var k: [String] = []
                k += ["中電", "港燈", "煤氣", "水務", "電費", "水費", "煤氣費", "寬頻", "broadband", "電話費", "管理費", "租金", "家居", "clp", "hk electric", "hong kong electric", "towngas", "water supplies", "hkbn", "smartone", "保險", "保費", "差餉", "地租", "地政總署", "insurance", "management fee", "家用", "交租", "房租", "供樓", "按揭", "水電煤", "家傭", "外傭", "孝親", "供養父母", "贍養費", "零用錢"]
                k += homeownerExpenseKeywords
                k += babyHomeKeywords
                // Round27：裝修工程全文鏡像（未知商戶靠全文
                // 分類）；家居排喺購物之前，油漆工程唔俾
                // 油漆材料搶走。
                k += renovationHomeTableKeywords
                // Round33：搬屋全文鏡像（未知商戶靠全文分類）。
                k += movingCategoryKeywords
                // Round46：水電煤寬頻電話全文鏡像（未知商戶
                // 靠全文分類）；商舖水電靠水電預檢先判雜費，
                // 充電上網費津貼靠預檢排除跟返交通薪金。
                k += utilitiesCategoryKeywords
                // Round56：住宅租金交租／租金退款收租全
                // 文鏡像（未知商戶靠全文分類）；津貼排喺
                // 上面薪金，租金津貼唔會變家居支出。
                k += rentExpenseKeywords
                k += rentIncomeKeywords
                return k
            }()))
            // Round25：婚禮全文鏡像（未知商戶靠全文分類）。
            v.append((.social, {
                var k: [String] = []
                k += ["利是", "紅包", "人情", "帛金", "賀禮"]
                k += weddingCategoryKeywords
                k += babySocialKeywords
                // Round38：喪禮全文鏡像（未知商戶靠全文
                // 分類）；津貼排喺上面薪金，殮葬費津貼唔
                // 會變社交支出。
                k += funeralExpenseKeywords
                k += funeralIncomeKeywords
                // Round43：壽宴生日宴全文鏡像（未知商戶靠
                // 全文分類）。
                k += diningSocialKeywords
                // Round52：利是聚會派對送禮夾錢／收利
                // 是退款全文鏡像（未知商戶靠全文分
                // 類）。
                k += socialExpenseKeywords
                k += socialIncomeKeywords
                return k
            }()))
            // Round39：法律全文鏡像（未知商戶靠全文分
            // 類）；教育排喺上面，法律課程唔會變其他。
            v.append((.other, legalCategoryKeywords))
            // Round41：健身全文鏡像（未知商戶靠全文分
            // 類）；用品購物排喺下面，瑜伽墊靠健身預檢先
            // 判購物，唔會俾呢度「瑜伽」搶做娛樂。
            v.append((.entertainment, {
                var k: [String] = []
                k += ["netflix", "spotify", "戲院", "cinema", "電影", "steam", "playstation", "nintendo", "迪士尼", "海洋公園", "youtube", "apple.com/bill", "itunes", "遊戲", "影院", "電影院", "ktv店", "ktv房", " ktv", "ktv ", "卡拉ok", "karaoke", "健身中心", "健身室", "fitness", "gym", "舒適堡"]
                k += fitnessBrandKeywords
                k += fitnessEntertainmentKeywords
                // Round42：興趣活動全文鏡像（未知商戶靠全文
                // 分類）；用品購物排喺下面，鋼琴靠興趣預檢先
                // 判購物，唔會俾呢度「鋼琴堂」搶做娛樂。
                k += hobbyEntertainmentKeywords
                // Round48：戲院演唱會主題公園 KTV 機舖
                // 課金全文鏡像（未知商戶靠全文分類）；串
                // 流訂閱排喺上面，Netflix 唔會俾呢度搶做
                // 娛樂，周邊購物靠娛樂預檢先判。
                k += entertainmentBrandKeywords
                k += entertainmentExpenseKeywords
                k += entertainmentIncomeKeywords
                // Round54：旅行開支酒店旅行團景點郵輪
                // ／退款全文鏡像（未知商戶靠全文分
                // 類）；津貼排喺上面薪金，旅遊津貼唔會
                // 變娛樂支出。
                k += travelLeisureKeywords
                k += travelLeisureIncomeKeywords
                return k
            }()))
            v.append((.beauty, {
                var k: [String] = []
                k += ["美容", "美甲", "salon", "理髮", "髮型", "髮廊", "美髮", "barber", "化妝品", "護膚", "facial"]
                // Round47：化妝品護膚品香水全文鏡像（未知商
                // 戶靠全文分類）。
                k += shoppingBeautyKeywords
                // Round49：美容品牌／剪髮染髮美甲脫毛醫
                // 美全文鏡像（未知商戶靠全文分類）。
                k += beautyBrandKeywords
                k += beautyExpenseKeywords
                k += beautyIncomeKeywords
                return k
            }()))
            v.append((.clothing, {
                var k: [String] = []
                k += babyClothingKeywords
                // Round47：買衫衫褲鞋襪手袋全文鏡像（未知商
                // 戶靠全文分類）。
                k += shoppingClothingKeywords
                return k
            }()))
            v.append((.shopping, {
                var k: [String] = []
                k += ["莎莎", "萬寧", "屈臣氏", "amazon", "taobao", "淘寶", "拼多多", "pinduoduo", "hktvmall", "hk tv mall", "zalora", "uniqlo", "zara", "購物", "百貨", "apple store", "豐澤", "百老匯", "電器", "watsons", "mannings", "sasa", "fortress", "蘇寧", "suning", "傢俬", "家具", "furniture", "ikea", "宜家", "實惠家居", "pricerite", "迪卡儂", "decathlon", "健身用品", "運動用品", "體育用品", "玩具", "樂高", "lego", "攝影器材", "器材費", "相機", "鏡頭"]
                k += babyShoppingKeywords
                k += renovationShoppingKeywords
                // Round42：興趣用品全文鏡像（未知商戶靠全文
                // 分類）；活動娛樂排喺上面，鋼琴堂靠興趣預檢
                // 先判娛樂。
                k += hobbyBrandKeywords
                k += hobbyShoppingKeywords
                // Round43：廚具餐具咖啡豆全文鏡像（未知商戶
                // 靠全文分類）；餐飲排喺上面，星巴克買咖啡
                // 豆靠餐飲預檢先判餐飲。
                k += diningShoppingKeywords
                // Round47：百貨商場網購電器品牌／購物泛稱／
                // 退款全文鏡像（未知商戶靠全文分類）；服飾美
                // 容排喺上面，買衫化妝品靠購物預檢先判。
                k += shoppingBrandKeywords
                k += shoppingExpenseKeywords
                k += shoppingIncomeKeywords
                return k
            }()))
            return v
        }()
        for (category, keywords) in rules where containsAny(haystack, keywords) {
            return category
        }
        return .other
    }

    // MARK: - 關鍵字表

    private static func containsAny(_ text: String, _ keywords: [String]) -> Bool {
        keywords.contains { keyword in
            // GH326：「payment」入面有「payme」子字串，
            // 裸子字串判斷會將英文付款訊息誤認做 PayMe
            // 錢包（戶口推斷／錢包種類／增值目的地全部
            // 中招）。payme 要 ASCII 字界：前後唔可以係
            // 英文字母；中文緊貼（payme增值／增值至payme）
            // 照認，唔俾中文 isLetter 擋走。
            keyword == "payme"
                ? containsPayMeWord(text)
                : text.contains(keyword)
        }
    }

    /// 訊息係咪真係提 PayMe（唔係 payment／payments
    /// 入面嘅子字串）。前後係英文字母嘅出現唔算，
    /// 繼續搵下一個；空格／標點／中文緊貼都算。
    private static func containsPayMeWord(_ text: String) -> Bool {
        let lower = text.lowercased()
        var searchRange = lower.startIndex ..< lower.endIndex
        while let range = lower.range(of: "payme", range: searchRange) {
            let beforeOK = range.lowerBound == lower.startIndex
                || !lower[lower.index(before: range.lowerBound)].isASCII
                || !lower[lower.index(before: range.lowerBound)].isLetter
            let afterOK = range.upperBound == lower.endIndex
                || !lower[range.upperBound].isASCII
                || !lower[range.upperBound].isLetter
            if beforeOK && afterOK { return true }
            if range.upperBound >= lower.endIndex { break }
            searchRange = range.upperBound ..< lower.endIndex
        }
        return false
    }

    private static let otpKeywords = [
        "驗證碼", "認證碼", "安全碼", "動態口令", "授權碼",
        "一次性密碼", "保安編碼", "動態密碼", "otp",
        "one-time password", "one time password", "verification code"
    ]

    /// OTP 授權字眼：同驗證碼＋數字碼一齊出現，代表付款未完成、等緊確認。
    private static let otpAuthorizationKeywords = [
        "正在付款", "正在進行", "即將付款", "授權付款", "授權交易", "確認付款",
        "authorize", "authorise", "to confirm your payment", "confirm the payment"
    ]

    /// 應繳／最低還款／結單備妥／未來扣賬通知字眼：錢未郁過，唔入帳。
    /// 有明確完成字眼嗰陣唔適用（見 parse() 2b）。
    private static let amountDueNoticeKeywords = [
        "應繳", "最低還款", "最低付款", "最低應付",
        "minimum payment", "minimum amount due", "min. payment",
        "amount due", "total due", "payment due", "balance due",
        "結單已備妥", "結單已發出", "月結單已", "電子結單已",
        "statement is ready", "statement ready", "e-statement is ready",
        "your statement",
        "即將扣賬", "預定扣賬", "scheduled debit",
        "will be debited", "will be charged", "will be credited", "will be paid"
    ]

    /// 未來扣賬／入賬通知：「將於 2027-01-01 扣賬 HKD 500」日期夾喺中間，
    /// 要「將於」＋扣賬類字眼一齊出現先算；淨係「信用卡將於…到期」
    /// 唔可以誤殺同一訊息入面嘅真簽賬。Round15 補未來入賬：
    /// 「薪金將於月底存入 HKD 30,000」「花紅將於下月發放」錢未到，
    /// 唔可以提早當收入入帳（有已存入／已入賬等明確完成字眼就照入）。
    private static func isFutureDebitNotice(_ lower: String) -> Bool {
        (lower.contains("將於") || lower.contains("將會"))
            && containsAny(lower, ["扣賬", "扣款", "繳付", "自動轉賬", "扣除",
                                   "存入", "入賬", "入帳", "發放", "出糧", "供款",
                                   // Round21：尾款／平台結算將於下週收到／
                                   // 結算，錢未到唔可以提早當收入。
                                   "收到", "收款", "結算",
                                   // Overnight round4 A10：股息／退款
                                   // 將於…派發／退回錢未到，以前提早
                                   // 當收入入帳。完成字眼 caller 豁免。
                                   "派發", "派息", "退回", "退款",
                                   "派送", "發還"])
    }

    /// Round21：營運開支簡寫（商業登記費／廣告費／推廣費／平台
    /// 抽佣…）入面嘅「登記／廣告／推廣」係開支名本身，唔係推廣
    /// 文案。推廣訊號少過兩組先豁免，真推廣（多組訊號）照忽略。
    private static func isGigExpenseShorthand(_ lower: String) -> Bool {
        containsAny(lower, ["商業登記", "公司註冊", "廣告費", "推廣費",
                            "平台抽佣", "會計師費", "共享工作空間"])
            && promoSignalCount(lower) < 2
    }

    /// Round25：婚禮開支簡寫（婚姻登記費／結婚註冊費）入面嘅
    /// 「登記」係開支名本身，唔係推廣文案。推廣訊號少過兩組
    /// 先豁免，婚展優惠（多組訊號）照忽略。
    private static func isWeddingShorthand(_ lower: String) -> Bool {
        weddingKind(in: lower) != nil && promoSignalCount(lower) < 2
    }

    /// Round26：出生登記費／出世紙簡寫入面嘅「登記」係
    /// 開支名本身，唔係推廣文案。只認登記類開支，嬰兒
    /// 用品優惠唔入呢度；推廣訊號少過兩組先豁免。
    private static func isBabyShorthand(_ lower: String) -> Bool {
        containsAny(lower, babyOtherKeywords)
            && promoSignalCount(lower) < 2
    }

    /// Round21：發出發票／報價／應收款係未收到嘅錢，唔係收入；
    /// 以前「已發出發票 HKD 10,000」會當轉賬＋待確認入帳，
    /// 之後真收款再入一次，雙重計算。已有明確完成字眼
    /// （已入賬／已收款／已繳付…）嗰陣唔適用，照常解析。
    private static func isUnpaidInvoiceNotice(_ lower: String) -> Bool {
        containsAny(lower, ["發出發票", "開出發票", "報價單", "報價",
                            "應收款", "待收款", "尚未收款", "未收款",
                            "逾期未付", "invoice issued", "quotation",
                            "amount receivable"])
            && !containsAny(lower, ["已收款", "收款成功", "收到款",
                                    "已收到", "客戶已付款", "客戶付款成功"])
    }

    /// Round65：真正完成、錢已經郁咗嘅字眼，俾下面四類
    /// 「未完成／設定／批核」守衛放行 completed control 用。
    /// 特登唔收 approved／批核／設立成功／申請成功呢啲批核
    /// 設定字眼，亦唔收裸「已收到」（「已收到付款請求／已收到
    /// 你嘅回覆」唔係收到錢）；要「已收到款」先算收到錢。
    private static let round65CompletedMoneyMovementKeywords = [
        "付款成功", "已付款", "已扣賬", "扣賬成功", "已扣款", "扣款成功",
        "交易成功", "消費成功", "簽賬成功", "已簽賬", "簽帳成功", "已簽帳",
        "轉賬成功", "轉帳成功", "已轉賬", "已轉帳", "已入賬", "已入帳",
        "已收款", "收款成功", "已收到款", "款項已收到", "已繳付", "繳付成功",
        "繳費成功", "已繳費", "還款成功", "已還款", "已存入", "增值成功",
        "已增值", "已退款", "退款成功",
        "payment successful", "paid successfully", "successfully paid",
        "transaction successful", "debited successfully",
        "successfully debited", "was debited", "has been debited",
        "debit successful", "credited successfully",
        "successfully credited", "was credited", "has been credited",
        "repayment successful", "successfully repaid",
        "instalment paid", "installment paid",
        "transferred successfully", "successfully transferred",
        "has been transferred"
    ]

    private static func hasRound65CompletedMoneyMovement(
        _ lower: String, extra: [String] = []
    ) -> Bool {
        containsAny(lower, round65CompletedMoneyMovementKeywords + extra)
    }

    /// Round65：付款請求／待收款通知。PayMe／FPS／支付寶等
    /// 「向你發出付款請求」「請求你付款」係叫你俾錢，唔係已
    /// 俾；「待收款／待入賬／收款處理中／支票待兌現／pending
    /// receipt」係錢未到。以前呢啲會當支出／收入提早入帳，
    /// 真俾／真收嗰陣再入一次雙重計算。請求已完成／已付款／
    /// 待收款已入賬等完成字眼照常解析。
    private static func isPaymentRequestOrPendingReceiptNotice(
        _ lower: String
    ) -> Bool {
        if hasRound65CompletedMoneyMovement(lower, extra: [
            "付款請求已完成", "收款請求已完成", "請求付款已完成",
            "payment request completed", "payment request fulfilled",
            "request has been paid"
        ]) {
            return false
        }
        let paymentRequest = containsAny(lower, [
            "付款請求", "收款請求", "請求付款", "請求收款", "請求你付款",
            "請求您付款", "要求你付款", "要求您付款", "索款請求",
            "付款邀請", "收款邀請", "邀請你付款", "邀請付款",
            "向你收款", "向您收款",
            "payment request", "request for payment", "money request",
            "requested payment", "requesting payment", "has requested",
            "requests payment", "request to pay", "sent you a request"
        ]) || (lower.contains("request")
            && containsAny(lower, ["pay", "payment", "money", "collect"]))
        let pendingReceipt = containsAny(lower, [
            "待收款", "待入賬", "待入帳", "待收賬", "待收帳",
            "收款待處理", "待處理收款", "收款處理中", "入賬處理中",
            "入帳處理中", "待確認收款", "收款待確認", "支票待兌現",
            "待兌現支票", "待清算", "待領取款項", "款項待領取",
            "紅包待領取", "待領取紅包", "待付款", "付款待處理",
            // Overnight round30：「發出紅包，待對方領取」
            // 對方未領錢未郁，以前當支出入帳兼冇待確認。
            "待對方領取",
            "付款處理中", "交易處理中", "轉賬處理中", "轉帳處理中",
            // Overnight round3：待處理／待確認變體以前漏咗，
            // 「退款待處理／待退款／轉賬待處理／付款待確認」當
            // 已完成入帳，錢真郁嗰陣再入一次雙重計算。完成
            // 字眼（已入賬／退款成功…）喺上面已放行，唔受影響。
            "退款待處理", "待退款", "轉賬待處理", "轉帳待處理",
            "付款待確認", "待確認付款", "提現待處理", "入賬待處理",
            "入帳待處理", "待轉賬", "待轉帳",
            "pending receipt", "receipt pending", "pending credit",
            "credit pending", "awaiting receipt", "pending incoming",
            "incoming payment pending", "pending funds", "funds pending",
            "pending collection", "awaiting collection",
            "cheque pending", "check pending", "pending cheque",
            "pending check", "payment to be received",
            "funds to be received", "amount to be received",
            "pending payment", "payment pending"
        ])
        // 裸「付款請求手續費 HKD 5」係費用簡寫，唔係請求本身；
        // 同時有待收款字眼嗰陣照忽略，唔俾手續費例外放行。
        if paymentRequest, !pendingReceipt,
           containsAny(lower, ["付款請求手續費", "付款請求費",
                               "收款請求手續費", "收款請求費"]) {
            return false
        }
        return paymentRequest || pendingReceipt
    }

    /// Round65：雙向短訊授權。銀行叫你「回覆 Y／是／1 確認
    /// 交易」「reply YES to authorise payment」係等緊授權，
    /// 未回覆就未扣賬；以前冇驗證碼數字嗰陣 OTP 守衛唔中，
    /// 會當已付款入帳，之後真扣賬再入一次。回覆後付款成功
    /// 嘅完成訊息照常解析；「回覆 STOP 取消」推廣冇確認／
    /// 交易字眼，唔入呢度（推廣守衛自己處理）。
    private static func isTwoWaySMSAuthorisationNotice(
        _ lower: String
    ) -> Bool {
        if hasRound65CompletedMoneyMovement(lower) {
            return false
        }
        let transactionWording = [
            "付款", "交易", "轉賬", "轉帳", "簽賬", "簽帳", "扣賬",
            "扣款", "消費", "提款", "匯款", "繳費", "還款", "增值",
            "授權", "payment", "transaction", "transfer", "purchase",
            "debit", "charge", "pay"
        ]
        let chineseReply = lower.contains("回覆")
            && containsAny(lower, ["確認", "授權", "批准", "同意"])
            && containsAny(lower, transactionWording)
        let chineseCodeReply = containsAny(lower, [
            "回覆y", "回覆 y", "回覆「y」", "回覆yes", "回覆 yes",
            "回覆是", "回覆「是」", "回覆1", "回覆 1", "回覆「1」",
            "回覆確認", "回覆授權"
        ]) && containsAny(lower, transactionWording)
        let englishReply = containsAny(lower, [
            "reply", "respond", "text back", "sms back"
        ]) && containsAny(lower, [
            "confirm", "authorise", "authorize", "authorisation",
            "authorization", "approve", "approval"
        ]) && containsAny(lower, transactionWording)
        let englishCodeReply = containsAny(lower, [
            "reply yes", "reply y", "reply 1", "respond yes",
            "text yes", "reply with yes", "reply with y",
            "reply to confirm", "reply to authorise",
            "reply to authorize", "reply to approve"
        ])
        let explicitTwoWay = containsAny(lower, [
            "雙向短訊", "雙向短信", "雙向訊息", "短訊授權", "短信授權",
            "訊息授權", "two-way sms", "two way sms", "2-way sms",
            "sms authorisation", "sms authorization",
            "authorise by sms", "authorize by sms",
            "authorisation by sms", "authorization by sms",
            "confirm by sms", "confirm via sms",
            "authorise via sms", "authorize via sms"
        ])
        let replyPattern = chineseReply || chineseCodeReply
            || englishReply || englishCodeReply
        // 裸「短訊授權費 HKD 10」係費用簡寫，唔係授權訊息。
        if explicitTwoWay, !replyPattern,
           containsAny(lower, ["授權費", "短訊費", "短信費", "訊息費"]) {
            return false
        }
        return replyPattern || explicitTwoWay
    }

    /// Round65：eDDA／直接扣賬授權／常行指示設立、更改、
    /// 暫停、取消、到期通知。訊息入面嘅金額通常係每月上限，
    /// 唔係扣咗嘅錢；以前「eDDA 已設立，每月上限 HKD 5,000」
    /// 「常行指示已取消，每月轉賬 HKD 10,000」會當支出／轉賬
    /// 入帳。真扣賬完成（eDDA 扣賬成功／常行指示轉賬成功／
    /// was debited）照常解析，唔俾設定判斷吞咗。
    private static func isDirectDebitInstructionLifecycleNotice(
        _ lower: String
    ) -> Bool {
        if hasRound65CompletedMoneyMovement(lower, extra: [
            "指示已執行", "已執行轉賬", "轉賬已執行", "扣賬已執行",
            "instruction executed", "debit executed",
            "payment collected", "debit collected", "amount collected",
            "successfully collected", "collected successfully"
        ]) {
            return false
        }
        let subject = containsAny(lower, [
            "edda", "e-dda", "電子直接扣賬授權", "電子直接付款授權",
            "直接扣賬授權", "直接付款授權", "直接扣賬指示",
            "自動轉賬授權", "自動付款授權", "自動轉賬指示",
            "自動付款指示", "常行指示", "standing instruction",
            "direct debit authorisation", "direct debit authorization",
            "direct debit mandate", "autopay instruction",
            "autopay authorisation", "autopay authorization",
            // 泛稱主體要夾住下面嘅設立／取消等生命週期字眼先算，
            // 「自動轉賬繳費：中電已扣賬」完成字眼上面已放行，
            // 裸「自動轉賬 HKD …」冇生命週期字眼唔入呢度。
            "自動轉賬", "直接扣賬", "直接付款", "autopay", "direct debit",
            // Overnight round4 A7：自動增值／充值設定同 eDDA
            // 設定一樣，金額係每次增值額唔係已郁嘅錢；真增值
            // 成功／已增值完成字眼上面已放行。
            "自動增值", "自動充值", "auto-reload", "auto reload",
            "auto top-up", "auto top up"
        ])
        guard subject else { return false }
        let lifecycle = containsAny(lower, [
            "設立", "設定", "建立", "新增", "登記", "取消", "終止",
            "更改", "修改", "修訂", "暫停", "恢復", "啟用", "停用",
            "失效", "到期", "屆滿", "生效",
            "set up", "setup", "set-up", "created", "cancelled",
            "canceled", "cancellation", "terminated", "amended",
            "modified", "suspended", "activated", "deactivated",
            "registered", "established", "expired", "now active",
            "is active", "active"
        ])
        let limitWording = containsAny(lower, [
            "上限", "限額", "limit", "maximum"
        ])
        guard lifecycle || limitWording else { return false }
        // 裸「eDDA 設立費／自動轉賬取消費 HKD 50」係費用簡寫；
        // 設定通知順帶提手續費但寫明上限嗰陣照忽略，唔拎上限
        // 當交易金額。
        if !limitWording,
           containsAny(lower, ["設立費", "設定費", "取消費", "更改費",
                               "登記費", "授權費"]) {
            return false
        }
        return true
    }

    /// Round65：BNPL 先買後付批核通知（Atome／Klarna／
    /// Afterpay／PayLater／先買後付／先享後付）。批咗申請／
    /// 信用額度唔係消費，金額係額度唔係支出；以前「Atome
    /// 申請已批核，信用額度 HKD 10,000」「Klarna application
    /// was approved, credit limit HKD 20,000」會當支出入帳
    /// （approved 仲喺明確完成表入面）。真付款／分期還款／
    /// 退款完成照常解析；批核金額「已入賬／已存入」係貸款
    /// 額度唔係收入，唔用嗰啲字眼放行，要退款寫明先放行。
    private static func isBNPLApprovalNotice(_ lower: String) -> Bool {
        let subject = containsAny(lower, [
            "atome", "klarna", "afterpay", "clearpay", "paylater",
            "pay later", "先買後付", "先享後付", "先消費後付款",
            "bnpl", "buy now pay later", "buy-now-pay-later",
            "hoolah", "splitit",
            // Overnight round4 A6：花唄／借唄額度批核同 BNPL
            // 批核一樣，批咗額度唔係消費；真付款／還款／退款
            // 完成字眼下面照放行。
            "花唄", "借唄"
        ])
        guard subject else { return false }
        if containsAny(lower, [
            "付款成功", "已付款", "已扣賬", "扣賬成功", "已扣款",
            "扣款成功", "交易成功", "消費成功", "簽賬成功", "已簽賬",
            "轉賬成功", "轉帳成功", "還款成功", "已還款", "已退款",
            "退款成功", "退款已入賬", "退款已入帳", "退款已存入",
            "payment successful", "paid successfully",
            "successfully paid", "transaction successful",
            "debited successfully", "successfully debited",
            "was debited", "has been debited", "debit successful",
            "repayment successful", "successfully repaid",
            "instalment paid", "installment paid",
            "refund credited", "refund successful", "refunded"
        ]) {
            return false
        }
        return containsAny(lower, [
            "批核", "批准", "核准", "已批", "批出", "申請成功",
            "成功申請", "開戶成功", "信用額度", "可用額度",
            "符合資格", "approved", "approval", "pre-approved",
            "preapproved", "granted", "credit limit", "spending limit",
            "limit of", "eligible"
        ])
    }

    /// Round66：錢已經返嚟嘅生命週期完成字眼——沖正／
    /// 交易撤銷／拒付成功入賬／部分退款，收入抵銷原支出。
    /// 裸「拒付／chargeback／reversal」唔入表：申請／爭議
    /// 處理中錢未返，見 isTransactionLifecycleNotice。
    private static let lifecycleIncomeKeywords = [
        "已沖正", "沖正成功", "交易沖正", "沖正入賬", "沖正已入賬",
        "交易已撤銷", "已撤銷交易", "交易撤銷成功", "撤銷交易成功",
        "取消交易並退款", "交易取消並退款", "取消交易已退款",
        "拒付成功", "拒付入賬", "拒付已入賬", "拒付金額已入賬",
        "部分退款", "partial refund",
        "reversal credited", "reversal successful",
        "transaction reversed", "reversed transaction",
        "chargeback credited", "chargeback won",
        "chargeback successful", "chargeback refund"
    ]

    /// Round66：拒付撤銷後銀行重新扣賬（representment）——
    /// 爭議輸咗，錢再出去，係支出唔係收入。
    private static func isChargebackRedebit(_ lower: String) -> Bool {
        (containsAny(lower, [
            "拒付撤銷", "拒付被撤銷", "爭議失敗", "拒付失敗重新扣賬",
            // Overnight round41：商戶勝訴／爭議調查完成商戶
            // 勝訴都係 representment；「已重新從信用卡扣除」
            // 金額夾喺重新同扣除中間，唔中重新扣賬連寫詞，
            // 以前跌做轉賬＋待確認。
            "商戶勝訴", "商户胜诉", "dispute resolved in merchant",
            "chargeback reversal", "chargeback reversed",
            "representment"
        ]) && containsAny(lower, [
            "重新扣賬", "重新扣款", "再扣賬", "再扣款", "已扣賬",
            "已扣款", "扣賬成功", "已重新", "重新從", "重新从",
            "扣除", "debited", "re-debited",
            "redebited", "charged again"
        ])) || (containsAny(lower, [
            "重新扣賬", "重新扣款"
        ]) && containsAny(lower, ["拒付", "爭議", "chargeback",
                                  "dispute"]))
    }

    /// Round66：交易生命週期未郁錢通知——預授權作廢
    /// （void）／取消授權、凍結解除（hold released）／
    /// 授權凍結、沖正／拒付／退款／兌現／提現處理中或
    /// 申請中。呢啲錢冇郁過或者未返到，成條忽略，唔好
    /// 當收入抵銷一筆根本冇入帳嘅預授權、亦唔好提早入
    /// 退款之後真入賬再入一次。真正完成嘅沖正／拒付
    /// 入賬／退款入賬／正式簽賬／重新扣賬照常解析；
    /// 作廢費／解除凍結費係真費用簡寫，唔入呢度。
    private static func isTransactionLifecycleNotice(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, ["作廢費", "作廢費用", "void fee",
                               "解除凍結費", "凍結解除費"]) {
            return false
        }
        let voidNotice = containsAny(lower, [
            "預授權作廢", "授權作廢", "交易作廢", "已作廢",
            "作廢成功", "取消授權", "授權取消", "授權已取消",
            "voided", "void successful", "void transaction",
            "transaction void", "authorization void",
            "authorisation void", "void authorization",
            "void authorisation"
        ])
        let holdNotice = containsAny(lower, [
            "解除凍結", "凍結解除", "凍結已解除", "預授權解除",
            "授權解除", "授權凍結", "凍結金額", "金額凍結",
            "hold released", "hold has been released",
            "release of hold", "authorization hold",
            "authorisation hold", "hold placed", "hold release"
        ])
        let pendingNotice = containsAny(lower, [
            "沖正處理中", "沖正申請", "交易撤銷處理中",
            "拒付處理中", "拒付申請", "爭議處理中",
            "已提交拒付", "提交拒付申請", "拒付爭議",
            "退款處理中", "部分退款處理中", "退款申請已提交",
            "退款待處理", "待退款",
            "兌現處理中", "兌現申請", "提現處理中",
            "reversal pending", "chargeback pending",
            "chargeback under review", "chargeback filed",
            "chargeback initiated", "dispute under review",
            "refund pending", "partial refund pending"
        ])
        guard voidNotice || holdNotice || pendingNotice else {
            return false
        }
        // 處理中優先： 「部分退款處理中／交易沖正處理中」
        // 入面嘅部分退款／交易沖正唔算完成，要寫明已入賬
        // 先放行；順帶提原付款成功／已扣賬一樣唔算。
        if pendingNotice {
            return !containsAny(lower, [
                "退款已入賬", "退款已入帳", "已退款",
                // Overnight round89 probe：「退款申請已提交，
                // 退款 HKD 450 已退回你的戶口」已退回係真完成，
                // 以前俾 pending 判斷吞走（申請未退回冇已退回，
                // 照忽略）。
                "已退回", "退回你的戶口", "退回你的户口",
                "沖正已入賬", "拒付已入賬", "refund credited",
                "chargeback credited", "reversal credited"
            ]) && !isChargebackRedebit(lower)
        }
        // 真正完成嘅錢郁放行：沖正／拒付入賬／退款入賬／
        // 重新扣賬；作廢／凍結解除之後正式簽賬成功／
        // 商戶已扣賬先係真支出。
        if containsAny(lower, lifecycleIncomeKeywords)
            || isChargebackRedebit(lower)
            || containsAny(lower, [
                "退款已入賬", "退款已入帳", "退款成功", "已退款",
                "refund credited", "refund successful"
            ]) {
            return false
        }
        // Overnight round49：「預授權凍結…結算後正式扣賬」
        // 嘅正式扣賬係未來結算，唔係已完成；以前俾呢度
        // 放行當支出靜默入帳，正式結算嗰陣雙重計算。
        // 「預授權結算，正式簽賬已扣賬」冇未來字眼照放行。
        if !pendingNotice,
           !(containsAny(lower, [
               "結算後正式", "稍後正式", "之後正式", "將正式",
               "後正式扣賬", "後正式簽賬", "稍後扣賬",
               "稍後簽賬"
           ]) && !containsAny(lower, [
               // 「預授權解除後正式簽賬…已扣除」係已完成，
               // 後正式只係次序唔係未來（round41 control）。
               "已扣除", "已扣賬", "已扣款", "簽賬成功",
               "扣賬成功"
           ])),
           containsAny(lower, [
               "正式簽賬成功", "正式扣賬成功", "正式簽賬",
               "正式扣賬", "簽賬成功", "商戶已扣賬",
               "商戶已扣款"
           ]) {
            return false
        }
        return true
    }

    /// Overnight round41：旅遊／網購／訂閱／退款爭議狀態
    /// 通知，錢未郁或者一早郁咗，唔係今次交易：
    /// (a) 未來先收費——入住時收取／將於…收取／will be
    /// charged、訂閱將於…續期／即將續期／will renew、試用
    /// 結束後將收取、會籍域名即將到期續費；
    /// (b) 物流狀態——訂單已發貨／包裹已簽收已送達／
    /// shipped／delivered 係已付款訂單嘅後續狀態，金額
    /// 係原訂單總額，入帳就同付款嗰筆雙重計算；
    /// (c) 未成交——買家出價／offer、訂單已取消未扣款、
    /// 訂閱已取消不再收費、未能收取／could not charge；
    /// (d) 退款爭議未完成——退款（金額夾中間）處理中／
    /// 正在處理／待確認／申請已收到／被拒絕、refund being
    /// processed／approved allow days／will be refunded、
    /// 爭議申請已收到調查中／dispute under review／
    /// provisional credit 處理中、叫你提出爭議。
    /// 真完成字眼（已付款／已扣除／購買成功／已退回／
    /// 已入賬／charged to／credited…）放行照常解析：
    /// 發貨同時寫已付款、取消訂閱同時扣最後一期、
    /// 退款處理完成已退回都唔吞。裸「已收到／approved／
    /// 已確認」唔算完成（收到申請／批核退款／確認預訂
    /// 都未郁錢）。
    private static func isCommerceLifecycleNotice(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, [
            "付款成功", "已付款", "已成功付款", "成功付款",
            "已扣賬", "已扣款", "已扣除",
            "交易成功", "消費成功", "購買成功", "已購買",
            "支付成功", "已支付", "成功收取", "已成功收取",
            "已收取", "已入賬", "已入帳", "已退回", "已退款",
            "退款成功", "已存入", "正式簽賬", "正式扣賬",
            // Overnight round73：儲值卡充值／增值成功夾積分
            // 將於年底到期，係真充值唔係續期到期提醒。
            "充值成功", "已充值", "增值成功", "已增值",
            // Overnight round81：信用卡還款成功夾積分將於
            // 年底到期，係真還款唔係到期提醒（裸「已成功」
            // 唔入表，免放行申請成功類通知）。
            "還款成功", "已成功還款", "還款已成功",
            "payment successful", "paid successfully",
            "charged to your", "has been charged",
            "charged successfully", "successfully charged",
            "purchased successfully", "billed to your",
            "出價成功", "投得", "auction won",
            "refund credited", "has been credited",
            "credited to your", "refund issued"
            // Overnight round73：「儲值卡充值 HKD 300 成功」
            // 金額夾喺充值同成功中間，唔中「充值成功」子串。
        ]) || (containsAny(lower, ["充值", "增值"])
               && lower.contains("成功"))
            // Overnight round81：「信用卡還款 HKD 8,000
            // 已成功」金額夾喺還款同成功中間，唔中複合詞。
            || (containsAny(lower, ["還款", "还款"])
                && lower.contains("成功")
                && !containsAny(lower, ["失敗", "失败"])) {
            return false
        }
        // (a) 未來先收費／續期試用到期提醒。
        if containsAny(lower, [
            "入住時收取", "入住時付款", "將收取", "將會收取",
            "will be charged", "will renew", "renew on",
            "即將續期", "將自動續期", "自動續期，年費",
            "自動續期，月費", "續期提醒", "試用期結束後將",
            "免費試用將於", "試用將於", "trial ends",
            "free trial ends", "即將到期", "將於下月到期",
            "将于明日到期", "將於明日到期", "會籍將於",
            "請盡快續期", "免費取消期限"
        ]) || (lower.contains("將於")
               && containsAny(lower, ["收取", "續期", "續訂",
                                      "到期", "出發"]))
            || (lower.contains("will be")
                && containsAny(lower, ["charged", "refunded"])) {
            return true
        }
        // (b) 物流狀態／行程提醒：原訂單一早俾咗錢。
        if containsAny(lower, [
            "已發貨", "已发货", "包裹已簽收", "包裹已签收",
            "已簽收", "已签收", "包裹已送達", "包裹已送达",
            "has been shipped", "has been delivered",
            "package has been delivered", "order has shipped",
            "航班將於明日出發", "航班将于明日出发",
            "航班將於", "flight departs tomorrow",
            "departs tomorrow", "祝旅途愉快", "have a great trip"
        ]) {
            return true
        }
        // (c) 未成交／取消冇扣款／出價／收費失敗。
        if containsAny(lower, [
            "訂單已取消", "订单已取消", "未有扣款", "未有收取",
            "沒有扣款", "没有扣款", "訂閱已取消", "已取消訂閱",
            "不會再收取", "不会再收取", "subscription has been cancelled",
            "subscription cancelled", "no further charge",
            "買家出價", "买家出价", "出價", "出价",
            "accept or decline", "未能收取", "未能成功收取",
            "could not charge", "unable to charge",
            "% off", "shop now", "free shipping over"
        ]) || (lower.contains("offered")
               && containsAny(lower, ["accept", "decline"])) {
            return true
        }
        // (d) 退款／爭議未完成：處理中、待確認、申請
        // 已收到、被拒、批核咗但未入賬、調查中。
        if containsAny(lower, [
            "退款", "退貨", "refund", "爭議", "dispute",
            "chargeback", "provisional credit", "臨時退款"
        ]), containsAny(lower, [
            "處理中", "处理中", "正在處理", "正在处理",
            "待確認", "待确认", "申請已收到", "申请已收到",
            "申請已提交", "申请已提交", "已拒絕", "已拒绝",
            "拒絕退款", "拒绝退款", "被拒絕", "被拒绝",
            "調查需時", "调查需时", "調查中", "调查中",
            "尚未退回", "尚未有結果", "尚未有结果",
            "預計", "预计", "將於", "将于", "will be refunded",
            "being processed", "under review", "allow 14 days",
            "allow 7 days", "allow 5 days", "please allow",
            "investigation may take", "pending investigation",
            "提出爭議", "提出争议", "received your dispute",
            "dispute for"
        ]) {
            return true
        }
        return false
    }

    /// Overnight round49：銀行／虛擬銀行／電子錢包未郁錢
    /// 狀態通知（corpus4 HK banks/fintech）：
    /// (a) 處理中／待兌現／待核實／待確認收款——支票存入
    /// 正在處理待兌現後入賬、轉數快轉賬正在處理、匯款
    /// 處理中預計到賬、收到匯款通知待核實、朋友轉賬待
    /// 你確認收款，錢未到／未出；
    /// (b) 批核／額度／上限——貸款已獲批核確認後將存入、
    /// 分期計劃已批核首期下月扣除、loan pre-approved
    /// up to、轉賬上限已調整，金額係額度唔係交易；
    /// (c) 收費／利率調整預告——銀行收費將於…調整、月費
    /// 改為…，未收取；
    /// (d) 外幣匯率報價——匯率提示／約得，唔係兌換成交；
    /// (e) 可疑交易封卡／交易被拒——偵測到可疑交易卡片
    /// 已封鎖、交易已被拒絕，錢冇郁；
    /// (f) 預定轉賬未執行——scheduled transfer will be
    /// executed；
    /// (g) 純結餘夾設定金額——餘額為…自動增值額…，增值
    /// 額係設定唔係已增值。
    /// 真完成字眼（已扣賬／付款成功／已入賬／已存入／
    /// 已成功轉出／credited…）放行照常解析；裸「已收到
    /// 通知／已批核／已調整」唔算完成。
    private static func isBankFintechNotice(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, [
            "付款成功", "已付款", "已成功付款", "成功付款",
            "已扣賬", "已扣款", "已扣除", "扣賬成功",
            // Overnight round73：匯款處理中但款項已從戶口
            // 扣除，錢已經出咗要入帳；淨係處理中預計到賬
            // （冇扣除字眼）照舊忽略，唔雙重計算。
            "戶口扣除", "户口扣除", "帳戶扣除", "账户扣除",
            "賬戶扣除", "戶口扣賬", "帳戶扣賬",
            "交易成功", "消費成功", "簽賬成功", "已簽賬",
            "支付成功", "已支付", "繳費成功", "繳付成功",
            "已繳費", "已繳付", "還款成功", "已還款",
            "已入賬", "已入帳", "已存入", "已退回", "已退款",
            "退款成功", "已到賬", "已到帳", "已領取",
            "增值成功", "已增值", "轉賬成功", "轉帳成功",
            "已轉賬", "已轉帳", "已成功轉出", "已成功匯出",
            "已匯出", "已收取", "已兌現", "兌現成功",
            "payment successful", "paid successfully",
            "transaction successful", "has been credited",
            "credited to your", "was credited",
            "has been debited", "was debited",
            "sent successfully", "successfully sent",
            "executed and sent", "transfer completed",
            "payment completed"
        ]) {
            return false
        }
        // (a) 處理中／待兌現／待核實／待確認收款。
        if containsAny(lower, [
            "支票", "轉賬", "轉帳", "匯款", "轉數快", "fps",
            "付款", "收款", "入賬", "入帳", "cheque", "check",
            "transfer", "remittance"
        ]), containsAny(lower, [
            "正在處理", "處理中", "待兌現", "待核實", "待核实",
            "待你確認收款", "待您確認收款", "待確認收款",
            "確認收款後", "預計稍後完成", "工作天到賬",
            "預計2個工作天到賬", "預計兩個工作天到賬",
            "核實後入賬", "核實後存入", "兌現後入賬",
            "being processed", "pending verification",
            "awaiting confirmation", "confirm to receive"
        ]) {
            return true
        }
        // (b) 批核／額度／上限調整。
        if containsAny(lower, [
            "貸款", "分期計劃", "分期计划", "信用額度",
            "loan", "instalment plan", "installment plan"
        ]), containsAny(lower, [
            "已獲批核", "已批核", "批核後", "確認後款項將",
            "確認後將存入", "首期下月", "首期將於",
            "pre-approved", "preapproved", "approved up to",
            "loan approved", "apply now"
        ]) {
            return true
        }
        if containsAny(lower, [
            "上限已調整", "上限已調整為", "限額已調整",
            "額度已提升", "額度已調整", "limit has been adjusted",
            "limit adjusted", "limit increased to"
        ]) {
            return true
        }
        // (c) 收費／利率調整預告。
        if containsAny(lower, [
            "銀行收費", "戶口月費", "月費", "年費", "利率",
            "收費", "bank fee", "monthly fee", "interest rate"
        ]), containsAny(lower, [
            "起調整", "起调整", "將於", "将于", "改為", "改为",
            "will change", "will be adjusted", "effective from"
        ]), containsAny(lower, [
            "調整", "调整", "改為", "改为", "change", "adjusted"
        ]) {
            return true
        }
        // (d) 外幣匯率報價。
        if containsAny(lower, [
            "匯率提示", "汇率提示", "匯率報價", "汇率报价",
            "約得", "约得", "exchange rate alert",
            "rate quote", "indicative rate"
        ]) {
            return true
        }
        // (e) 可疑交易封卡／交易被拒。
        if containsAny(lower, [
            "可疑交易", "suspicious transaction",
            "suspicious activity"
        ]), containsAny(lower, [
            "封鎖", "封锁", "凍結", "冻结", "blocked",
            "frozen", "請即聯絡", "请即联系", "contact us"
        ]) {
            return true
        }
        if containsAny(lower, [
            "交易已被拒絕", "交易被拒絕", "付款已被拒絕",
            "已被拒絕", "已被拒绝", "transaction declined",
            "payment declined", "card declined"
        ]) {
            return true
        }
        // (f) 預定轉賬未執行。
        if containsAny(lower, [
            "scheduled transfer", "scheduled payment",
            "預定轉賬", "預定轉帳", "預約轉賬", "預約轉帳"
        ]), containsAny(lower, [
            "will be executed", "will be debited",
            "will be sent", "將於", "将于", "稍後執行",
            "稍后执行"
        ]) {
            return true
        }
        // (g) 純結餘夾設定金額。
        if containsAny(lower, [
            "餘額為", "餘額为", "結餘為", "結餘为",
            "balance is", "your balance is"
        ]), containsAny(lower, [
            "自動增值額", "增值額", "自動增值", "auto-reload",
            "auto reload", "top-up amount"
        ]) {
            return true
        }
        return false
    }

    /// Overnight round57：政府公共／醫療／教育／物業
    /// 租金／強積金薪酬未郁錢通知——
    /// (a) 津貼補貼資格／可獲／可領取未申請未領；
    /// (b) 消費券將獲發／將派發／詳情稍後公布；
    /// (c) 寬減上限／將抵扣、醫療券制度金額；
    /// (d) 課程招生月費、學費分期截止日；
    /// (e) 租金將調整（中英）；
    /// (f) 按金／佣金報價式金額（簽約時繳付／成交後
    /// 收取／入院到診時繳付）；
    /// (g) 報銷／索償申請審核中、獎學金將發放（中英）。
    /// 真完成字眼（已存入／已發放／已抵扣／已賠付／
    /// 已繳付／paid into…）放行照常解析；裸「已批核／
    /// 已提交／已收到／登記成功」唔算完成。
    private static func isPublicServiceNotice(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, [
            "付款成功", "已付款", "已成功付款", "成功付款",
            "已扣賬", "已扣款", "已扣除", "扣賬成功",
            "交易成功", "支付成功", "已支付",
            "繳費成功", "繳付成功", "已繳費", "已繳付",
            "已入賬", "已入帳", "已存入", "已退回", "已退款",
            "退款成功", "已到賬", "已到帳", "已領取",
            "已發放", "已抵扣", "已賠付", "已扣減",
            "已用於", "已收取", "已轉賬", "已轉帳",
            "payment successful", "paid successfully",
            "has been credited", "credited to your",
            "was credited", "has been debited",
            "was debited", "paid into your account",
            "has been paid", "payment completed"
        ]) {
            return false
        }
        // (a) 津貼／補貼／援助資格、可獲、可領取。
        if containsAny(lower, [
            "津貼", "補貼", "援助金", "消費券", "醫療券",
            "allowance", "subsidy", "voucher"
        ]), containsAny(lower, [
            "申請資格", "符合資格", "合資格", "每月可獲",
            "可獲", "可領取", "請遞交申請", "請於下月",
            "起領取", "eligible", "you may claim",
            "available for collection"
        ]) {
            return true
        }
        // (b) 消費券／派發預告。
        if containsAny(lower, [
            "將獲發", "將派發", "將會派發", "宣布將派發",
            "詳情稍後公布", "發放日期稍後公布",
            "稍後公布", "will be disbursed",
            "will be issued", "to be announced"
        ]) {
            return true
        }
        // (c) 寬減上限／將抵扣；醫療券制度金額。
        if containsAny(lower, ["寬減", "宽减"]),
           containsAny(lower, ["上限", "將於", "将于",
                               "下一期", "抵扣"]) {
            return true
        }
        if containsAny(lower, ["醫療券", "医疗券"]),
           containsAny(lower, ["每年金額", "每年金额",
                               "合資格", "可使用",
                               "餘額", "余额"]) {
            return true
        }
        // (d) 課程招生；學費分期截止日。
        if containsAny(lower, ["招生", "現正招生", "now enrolling"]),
           containsAny(lower, ["月費", "學費", "課程",
                               "補習", "tuition", "course"]) {
            return true
        }
        if containsAny(lower, ["學費", "tuition"]),
           containsAny(lower, ["截止日期", "截止日",
                               "due date", "payment deadline"]) {
            return true
        }
        // (e) 租金將調整。
        if containsAny(lower, ["租金", "月租", "rent"]),
           containsAny(lower, ["將於下月起調整", "將調整至",
                               "調整至", "加租至",
                               "will increase to",
                               "will be adjusted to"]) {
            return true
        }
        // (f) 按金／佣金／診金報價式金額。
        if containsAny(lower, [
            "簽約時繳付", "签约时缴付", "成交後收取",
            "成交后收取", "入院時繳付", "到診時繳付",
            "請於入院時", "請於到診時",
            "payable on signing", "payable upon admission"
        ]) {
            return true
        }
        // (g) 報銷／索償審核中；獎學金將發放。
        if containsAny(lower, [
            "報銷", "索償", "claim", "reimbursement"
        ]), containsAny(lower, [
            "待批核", "待審批", "審核中", "审核中",
            "現正審核", "申請已提交", "申请已提交",
            "under review", "being reviewed",
            "claim received", "pending approval"
        ]) {
            return true
        }
        if containsAny(lower, ["獎學金", "奖学金", "scholarship"]),
           containsAny(lower, ["將於", "将于", "稍後發放",
                               "will be disbursed",
                               "頒獎典禮", "颁奖典礼"]) {
            return true
        }
        return false
    }

    /// Overnight round65：投資／平台收入／慈善／汽車／寵物
    /// 家居未郁錢通知——新股認購截止入場費、買賣訂單取消／
    /// 處理中、收益預估、捐款退稅證明、月捐將開始扣除、
    /// 隧道費月結單到期、預約確認到場先俾錢。以前當支出／
    /// 收入／轉賬靜默入帳，真成交／真發放／真扣除嗰陣雙重
    /// 計算。守衛自己認完成字眼放行（已成交／已扣除成功／
    /// 已存入／已繳付…），裸「已確認／已發出／登記」唔算
    /// 完成，completed control 唔會俾吞。
    private static func isGigCharityCarHomeNotice(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, [
            "付款成功", "已付款", "已成功付款", "成功付款",
            "已扣賬", "已扣款", "已扣除成功", "扣除成功",
            "交易成功", "支付成功", "已支付",
            "繳費成功", "繳付成功", "已繳費", "已繳付",
            "已入賬", "已入帳", "已存入", "已退回", "已退款",
            "退款成功", "已到賬", "已到帳", "已成交",
            "成交金額", "已發放", "已賠付", "已領取",
            "payment successful", "paid successfully",
            "has been credited", "credited to your",
            "was credited", "has been debited",
            "was debited", "paid into your account",
            "has been paid", "payment completed"
        ]) {
            return false
        }
        // (a) 新股認購截止／入場費預告。
        if containsAny(lower, ["新股認購", "認購新股", "ipo"]),
           containsAny(lower, ["將於", "将于", "截止", "入場費",
                               "入场费", "即將截止", "subscription closes"]) {
            return true
        }
        // (b) 買賣訂單取消／處理中／預計金額，未成交。
        if containsAny(lower, ["買入訂單", "賣出訂單", "買入委託",
                               "賣出委託", "buy order", "sell order"]),
           containsAny(lower, ["已取消", "取消", "處理中", "处理中",
                               "預計金額", "预计金额", "未成交",
                               "cancelled", "canceled", "pending"]) {
            return true
        }
        // (c) 收益預估／預計收入未結算發放。
        if containsAny(lower, ["收益預估", "收益预估", "預估收益",
                               "預計收入", "预计收入",
                               "estimated earnings",
                               "estimated revenue"]),
           containsAny(lower, ["預估", "預計", "预估", "预计",
                               "結算為準", "结算为准", "將於",
                               "将于", "estimated"]) {
            return true
        }
        // (d) 捐款退稅證明／月捐將開始／將扣除。
        if containsAny(lower, ["捐款", "月捐", "donation"]),
           containsAny(lower, ["退稅證明", "退税证明",
                               "登記成為月捐者", "登记成为月捐者",
                               "將於下期開始", "将于下期开始",
                               "將於下月", "将于下月",
                               "下月1日扣除", "下期開始"]) {
            return true
        }
        // (e) 隧道費／泊車費月結單到期，未繳。
        if containsAny(lower, ["隧道費", "隧道费", "泊車費",
                               "停車費", "易通行"]),
           containsAny(lower, ["月結單", "月结单", "結單金額",
                               "到期日", "到期繳", "請繳付"]) {
            return true
        }
        // (f) 預約確認、到場／完成服務後先俾錢。
        // Overnight round73：「請到場時付款」夾「時」唔中
        // 「到場付款」，課堂預約確認當支出入帳，補寫法。
        if containsAny(lower, ["預約已確認", "预约已确认",
                               "預約確認", "booking confirmed",
                               "appointment confirmed"]),
           containsAny(lower, ["到場時繳付", "到场时缴付",
                               "到場付款", "到場時付款",
                               "到场时付款", "完成服務後付款",
                               "完成服务后付款", "服務後付款",
                               "pay at", "payable on"]) {
            return true
        }
        return false
    }

    /// Overnight round73：飲食零售／美容健身娛樂／跨境匯款／
    /// 小生意專業服務／儲值會籍未郁錢通知——菜單價目、訂座
    /// 提醒人均消費、排隊叫號預計消費、門票即將開售票價、
    /// 匯款申請待審批、客戶承諾付款尚未收到、套票剩餘堂數
    /// 價值。以前當支出／轉賬靜默入帳，真俾錢／真匯出／真
    /// 收款嗰陣雙重計算。守衛自己認完成字眼放行（已扣除／
    /// 付款成功／充值成功／已成功匯出／已入賬…），裸「已
    /// 預訂／已提交／承諾」唔算完成，control 唔會俾吞。
    private static func isDiningRetailBusinessNotice(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, [
            "付款成功", "已付款", "已成功付款", "成功付款",
            "已扣賬", "已扣款", "已扣除", "扣除成功",
            "交易成功", "支付成功", "已支付", "消費成功",
            "繳費成功", "繳付成功", "已繳費", "已繳付",
            "已入賬", "已入帳", "已存入", "已退回", "已退款",
            "退款成功", "已到賬", "已到帳", "充值成功",
            "已充值", "增值成功", "已增值", "已成功匯出",
            "已匯出", "轉賬成功", "轉帳成功", "已轉賬",
            "已轉帳", "已收款", "收款成功",
            "payment successful", "paid successfully",
            "has been credited", "credited to your",
            "was credited", "has been debited",
            "was debited", "has been paid",
            "payment completed"
        ]) {
            return false
        }
        // (a) 菜單／價目更新、歡迎訂座，套餐價唔係消費。
        if containsAny(lower, ["菜單更新", "菜單", "餐牌",
                               "價目表", "价目表", "menu update"]),
           containsAny(lower, ["歡迎訂座", "欢迎订座",
                               "二人套餐", "套餐價", "套餐价",
                               "訂座", "订座"]) {
            return true
        }
        // (b) 訂座提醒／排隊叫號，人均／預計消費未俾。
        if containsAny(lower, ["訂座提醒", "订座提醒",
                               "排隊叫號", "排队叫号",
                               "前面仲有", "前面还有"]),
           containsAny(lower, ["人均消費", "人均消费",
                               "預計消費", "预计消费",
                               "消費約", "消费约", "已預訂",
                               "已预订"]) {
            return true
        }
        // (c) 門票即將開售，票價唔係已買票。
        if containsAny(lower, ["即將開售", "即将开售",
                               "開售提醒", "开售提醒",
                               "即將公開發售", "即将公开发售"]),
           containsAny(lower, ["票價", "票价", "門票",
                               "门票", "敬請留意"]) {
            return true
        }
        // (d) 匯款申請已提交待審批，錢未出。
        if containsAny(lower, ["匯款申請", "汇款申请",
                               "remittance application"]),
           containsAny(lower, ["待銀行審批", "待银行审批",
                               "待審批", "待审批", "審批中",
                               "审批中", "已提交"]) {
            return true
        }
        // (e) 客戶承諾付款但尚未收到，唔係收入／轉賬。
        if containsAny(lower, ["承諾下星期付款", "承诺下星期付款",
                               "承諾付款", "承诺付款",
                               "答應付款", "答应付款"]),
           containsAny(lower, ["尚未收到", "尚未收到款",
                               "未收到", "尚未入賬",
                               "尚未入帐"]) {
            return true
        }
        // (f) 套票剩餘堂數／次數價值，堂一早俾咗錢。
        if containsAny(lower, ["剩餘堂數", "剩余堂数",
                               "剩餘次數", "剩余次数",
                               "套票剩餘", "套票剩余"]),
           containsAny(lower, ["價值", "价值", "仲有",
                               "还有", "通知"]) {
            return true
        }
        return false
    }

    /// Overnight round81：分期貸款／積分里數／家庭照顧／
    /// 牌照罰款法律未郁錢通知（corpus8）：
    /// (a) 開戶／簽賬獎賞高達夾條件——存入維持／消費滿／
    /// 登記後先有，金額係上限唔係已入賬；
    /// (b) 院舍／托兒／服務月費將調整下月生效——未繳新價；
    /// (c) 積分／里數兌換實付零元——冇現金郁，兌換價值
    /// （年費 HKD 900 已扣減賬單、實付 HKD 0）唔係支出；
    /// (d) 按揭貸款已存入賣方／律師戶口——放款俾賣方，
    /// 跟 round23 設計唔入帳（唔係收入、唔係日常支出）。
    /// (c)(d) 本身有完成字眼，先判；(a)(b) 有真完成字眼
    /// （已存入／已入賬／已繳付／還款成功…）放行照入。
    private static func isLoanPointsFamilyLegalNotice(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, ["積分兌換", "积分兑换",
                               "里數兌換", "里数兑换"]),
           containsAny(lower, ["實付 hkd 0", "實付hkd 0",
                               "實付現金 hkd 0", "實付現金hkd 0",
                               "實付 hk$0", "實付hk$0",
                               "cash portion hkd 0"]) {
            return true
        }
        // Overnight round81：「信用卡還款 HKD 8,000 失敗」
        // 金額夾喺還款同失敗中間，唔中「還款失敗」子串，
        // 以前當轉賬入帳；有成功字眼（今次成功）唔入。
        if containsAny(lower, ["還款", "还款"]),
           containsAny(lower, ["失敗", "失败"]),
           !lower.contains("成功") {
            return true
        }
        if containsAny(lower, ["按揭貸款", "按揭贷款",
                               "按揭放款", "mortgage loan"]),
           containsAny(lower, ["已存入", "存入"]),
           containsAny(lower, ["律師", "律师", "賣方", "卖方",
                               "solicitor", "seller"]) {
            return true
        }
        if containsAny(lower, [
            "付款成功", "已付款", "已扣賬", "已扣款", "已扣除",
            "繳付成功", "已繳付", "還款成功", "已成功還款",
            "已入賬", "已入帳", "已存入", "已發放", "已发放",
            "已退回", "轉賬成功", "已轉賬", "has been credited",
            "credited to your", "payment successful"
        ]) {
            return false
        }
        if containsAny(lower, ["獎賞高達", "奖赏高达",
                               "回贈高達", "回赠高达",
                               "獎賞", "奖赏", "回贈", "回赠"]),
           containsAny(lower, ["高達", "高达"]),
           containsAny(lower, ["存入", "維持", "维持",
                               "消費滿", "消费满", "登記後",
                               "登记后", "並維持", "并维持"]) {
            return true
        }
        if containsAny(lower, ["月費將調整", "月费将调整",
                               "將調整至", "将调整至",
                               "費用將調整", "费用将调整",
                               "收費將調整", "收费将调整"]),
           containsAny(lower, ["生效", "下月", "下个月"]) {
            return true
        }
        return false
    }

    /// Overnight round89：公用事業電訊／交通營運商／政府
    /// 學校／醫療／保險索償／退款 chargeback／跨境電子錢包／
    /// 薪酬花紅強積金未郁錢通知（corpus9）：
    /// (a) 保險公司已直接向醫院支付＋毋須付款——錢冇經用戶
    /// 戶口，唔係用戶支出（自己俾自付額／診金照入）；
    /// (b) 保費假期＋毋須繳付——今期冇俾錢；
    /// (c) 已向商戶提出退款申請＋等待回覆——退款未退回，
    /// 以前俾「已」字拗做收入（真退回已退回戶口照入）；
    /// (d) 電費／車費／收費將於下月調整——未繳新價（round81
    /// 只認月費將調整／將調整至，電費將於下月調整漏咗）；
    /// (e) 爭議款項調查進行中＋未有暫時存入——錢未郁（暫時
    /// 存入戶口嘅 provisional credit 照入收入）；
    /// (f) 薪金上調／薪酬調整下月下期生效——未出糧。
    /// (a)(b)(c) 本身有完成／申請字眼，先判；(d)(e)(f) 有真
    /// 完成字眼（已繳付／已存入／已退回／已入賬…）放行照入。
    private static func isUtilityTransportClaimNotice(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, ["直接向醫院支付", "直接向医院支付",
                               "直接支付予醫院", "直接支付予医院",
                               "directly to the hospital",
                               "direct settlement"]),
           containsAny(lower, ["毋須付款", "毋须付款",
                               "毋須繳付", "毋须缴付",
                               "無需付款", "无需付款",
                               "no payment required",
                               "保險公司", "保险公司",
                               "insurer"]),
           // Overnight round89 probe：直接結算夾真索償已存入
           // 用戶戶口／自付額已付款，嗰截係用戶錢，唔可以
           // 成條吞（金額揀邊個交返金額候選＋待確認）。
           !containsAny(lower, ["已存入你的", "已存入戶口",
                                "已存入户口", "已入賬", "已入帐",
                                "自付額", "自付额"]) {
            return true
        }
        if containsAny(lower, ["保費假期", "保费假期",
                               "premium holiday"]),
           containsAny(lower, ["毋須繳付", "毋须缴付",
                               "毋須付款", "毋须付款",
                               "無需繳付", "无需缴付"]) {
            return true
        }
        if containsAny(lower, ["提出退款申請", "提出退款申请",
                               "退款申請已提交", "退款申请已提交",
                               "已申請退款", "已申请退款"]),
           containsAny(lower, ["等待", "等候", "回覆", "回复",
                               "處理中", "处理中", "審批中",
                               "审批中"]),
           !containsAny(lower, ["已退回", "已存入", "已入賬",
                                "已入帐", "退款成功"]) {
            return true
        }
        if containsAny(lower, [
            "付款成功", "已付款", "已扣賬", "已扣款", "已扣除",
            "繳付成功", "已繳付", "已入賬", "已入帳", "已存入",
            "已發放", "已发放", "已退回", "轉賬成功", "已轉賬",
            "增值成功", "已成功", "has been credited",
            "credited to your", "payment successful",
            "paid successfully", "debited successfully"
        ]) {
            return false
        }
        if containsAny(lower, ["電費", "电费", "車費", "车费",
                               "收費", "收费", "月費", "月费",
                               "費用", "费用", "票價", "票价"]),
           containsAny(lower, ["將於下月調整", "将于下月调整",
                               "將調整", "将调整",
                               "下月起調整", "下月起调整",
                               "下月調整", "下月调整"]) {
            return true
        }
        if containsAny(lower, ["爭議款項", "争议款项",
                               "爭議交易", "争议交易",
                               "disputed transaction",
                               "chargeback"]),
           containsAny(lower, ["調查進行中", "调查进行中",
                               "調查中", "调查中",
                               "under investigation",
                               "investigation in progress"]),
           !containsAny(lower, ["暫時存入", "暂时存入",
                                "已存入", "已扣除"]) {
            return true
        }
        if containsAny(lower, ["薪金上調", "薪金上调",
                               "薪酬調整", "薪酬调整",
                               "薪金調整", "薪金调整",
                               "salary adjustment",
                               "salary increase"]),
           containsAny(lower, ["下月", "下期", "將於", "将于",
                               "生效", "next month"]) {
            return true
        }
        return false
    }

    /// Overnight round97：物業／寵物／旅遊未郁錢通知
    /// （corpus10）：
    /// (a) 物業估價報告／單位估值約——估值唔係交易，以前
    /// 當轉賬靜默入帳（估價費已付款係真支出，照入）；
    /// (b) 租約續期邀請＋新租金請回覆——未簽未俾，以前
    /// 當租金支出入帳（租金已扣除夾續期邀請照入）；
    /// (c) 疫苗／檢查提醒＋請預約／費用約——未做未俾，
    /// 以前當醫療支出入帳（疫苗已付款夾提醒照入）。
    /// 三款都自己認完成字眼放行，control 唔吞。
    private static func isPropertyPetTravelNotice(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, ["已付款", "付款成功", "已扣除",
                               "已扣賬", "已繳付", "已轉賬",
                               "已存入", "已入賬", "已退回",
                               "已抵扣", "成功繳付", "繳付成功",
                               "paid successfully",
                               "payment successful",
                               "has been deducted",
                               "deducted from your"]) {
            return false
        }
        // Overnight round97 probe：英文充電／泊車收費將
        // 調整／明日先扣除係未郁錢（已扣除完成照入，
        // 上面放行表認 has been deducted）。
        if containsAny(lower, ["ev charging", "charging fee",
                               "parking fee", "充電收費",
                               "充电收费", "泊車費", "泊车费"]),
           containsAny(lower, ["price adjustment",
                               "will be deducted",
                               "將於下月調整", "将于下月调整",
                               "明日扣除", "tomorrow"]) {
            return true
        }
        if containsAny(lower, ["物業估價", "物业估价",
                               "估價報告", "估价报告",
                               "單位估值", "单位估值",
                               "物業估值", "物业估值",
                               "估值約", "估值约",
                               "property valuation"]),
           // 差餉物業估價署係政府部門名，唔係估價報告
           !containsAny(lower, ["估價署", "估价署"]) {
            return true
        }
        if containsAny(lower, ["租約續期邀請", "租约续期邀请",
                               "續期邀請", "续期邀请",
                               "續租邀請", "续租邀请",
                               "lease renewal invitation"]),
           containsAny(lower, ["新租金", "請回覆", "请回复",
                               "請於", "请于", "new rent"]) {
            return true
        }
        if containsAny(lower, ["疫苗提醒", "檢查提醒",
                               "检查提醒", "覆診提醒",
                               "复诊提醒", "牙科提醒",
                               "vaccination reminder"]),
           containsAny(lower, ["請預約", "请预约", "將到期",
                               "将到期", "費用約", "费用约",
                               "please book"]) {
            return true
        }
        return false
    }

    /// Round22：牌費／車保續保／違泊定額罰款通知書係未俾嘅錢，
    /// 唔係支出；以前「定額罰款通知書 HKD 320」「車保續保通知，
    /// 保費 HKD 8,000 請繳付」會提早入帳，真俾錢嗰陣再入一次，
    /// 雙重計算。要有車主收費字眼＋到期／通知／未繳字眼先算，
    /// 裸簡寫「定額罰款 HKD 320／牌費 HKD 5,794」照當支出；
    /// 已有明確完成字眼（已繳付…）嗰陣 caller 唔適用，照常解析。
    private static func isCarDueNotice(_ lower: String) -> Bool {
        containsAny(lower, ["牌費", "車輛牌照", "行車證", "車保",
                            "汽車保險", "車輛保險", "定額罰款",
                            "交通罰款", "違例泊車", "違泊",
                            "月租車位", "停車月租", "車位租金"])
            && containsAny(lower, ["到期", "續保", "續牌", "請繳付",
                                   "須繳付", "未繳", "逾期", "通知書",
                                   "繳付期限", "請於"])
    }

    /// Round23：按揭供款／管理費／差餉／火險通知書係未俾嘅錢，
    /// 唔係支出；以前「按揭供款 HKD 18,500 未繳」「差餉通知書
    /// HKD 1,234」會提早入帳，真俾錢嗰陣再入一次，雙重計算。
    /// 要有業主收費字眼＋到期／通知／未繳字眼先算，裸簡寫
    /// 「供樓 HKD 18,500／管理費 HKD 2,100」照當支出；已有明確
    /// 完成字眼（已繳付…）嗰陣 caller 唔適用，照常解析。
    private static func isHomeownerDueNotice(_ lower: String) -> Bool {
        containsAny(lower, ["按揭供款", "按揭還款", "供樓", "樓按",
                            "管理費", "物業管理費", "差餉", "地租",
                            "火險", "家居保險", "維修基金", "大廈維修"])
            && containsAny(lower, ["到期", "請繳付", "須繳付", "未繳",
                                   "尚未繳付", "逾期", "通知書",
                                   "繳付期限", "請於", "未付款"])
    }

    /// Round23：按揭批核／放款通知——貸款額唔係收入亦唔係支出。
    /// 有供款／還款扣賬字眼嗰陣唔算（嗰啲係真供款，照入帳）。
    private static func isMortgageApprovalNotice(_ lower: String) -> Bool {
        containsAny(lower, ["按揭", "樓按", "房屋貸款", "住屋貸款",
                            "mortgage", "home loan"])
            && containsAny(lower, ["已批核", "批核通知", "成功批核",
                                   "貸款批核", "已批出", "批出貸款",
                                   "按揭放款", "貸款放款", "已放款",
                                   "放款通知", "loan approved",
                                   "mortgage approved", "drawdown"])
            && !containsAny(lower, ["供款", "還款", "已扣賬", "已扣款",
                                    "已繳付", "付款成功", "repayment"])
    }

    /// Round24：投資通知但錢未郁——股價到價提示、未成交委託、
    /// 派息預告／除淨日、追繳保證金、持倉市值快照，唔係交易；
    /// 以前「股價提示 HKD 320」「持倉市值 HKD 500,000」會當
    /// 轉賬＋待確認入帳，之後真成交／真派息再入一次雙重計算。
    /// 已有明確完成字眼（已入賬／已扣賬…）嗰陣 caller 唔適用，
    /// 照常解析；部分成交係真交易，唔入呢度。
    private static func isInvestmentNotice(_ lower: String) -> Bool {
        if containsAny(lower, ["股價提示", "到價提示", "價格提示",
                               "股價到達", "price alert"]),
           !containsAny(lower, ["成交", "已買入", "已賣出"]) {
            return true
        }
        if containsAny(lower, ["未成交", "尚未成交", "委託已提交",
                               "訂單已提交", "掛單中",
                               "order submitted", "pending order"]),
           !containsAny(lower, ["已成交", "成交金額", "部分成交"]) {
            return true
        }
        // Overnight round4：基金贖回／認購申請已提交、定期
        // 存款將於…到期，錢未郁，以前提早當支出／收入入帳，
        // 真入賬嗰陣再入一次。完成字眼 caller 豁免。
        if containsAny(lower, ["贖回申請", "贖回處理中",
                               "認購申請", "申購申請",
                               "redemption request",
                               "subscription request"]),
           !containsAny(lower, ["已入賬", "已入帳", "贖回成功",
                                "已贖回"]) {
            return true
        }
        if containsAny(lower, ["定期存款", "定期"]),
           containsAny(lower, ["將於", "將會"]),
           lower.contains("到期"),
           !containsAny(lower, ["已入賬", "已入帳", "已存入",
                                "本息已", "到期本金已"]) {
            return true
        }
        if containsAny(lower, ["派息預告", "股息預告", "除淨日",
                               "預計派息", "將派息", "派息日為"]),
           !containsAny(lower, ["已入賬", "已入帳", "已派息"]) {
            return true
        }
        if containsAny(lower, ["追繳保證金", "補倉通知", "孖展追繳",
                               "margin call"]),
           containsAny(lower, ["請存入", "須存入", "請於", "通知"]) {
            return true
        }
        if containsAny(lower, ["持倉市值", "證券戶口結餘",
                               "證券賬戶結餘", "證券帳戶結餘",
                               "投資戶口結餘", "portfolio value"]),
           investmentKind(in: lower) == nil {
            return true
        }
        return false
    }

    /// Round25：婚禮預算／報價／每圍價／未付尾款係未俾嘅錢，
    /// 唔係支出；以前「婚禮預算 HKD 300,000」「酒席每圍
    /// HKD 12,888」會當轉賬／支出入帳，真俾訂金嗰陣再入
    /// 一次，雙重計算。明細同時寫明訂金嗰陣唔入呢度（入帳
    /// 訂金嗰筆）；已有明確完成字眼嗰陣 caller 唔適用。
    private static func isWeddingNotice(_ lower: String) -> Bool {
        if containsAny(lower, ["婚禮預算", "結婚預算", "婚宴預算",
                               "婚禮報價", "婚宴報價", "酒席報價",
                               "婚紗報價", "婚禮套餐價", "婚宴價目",
                               "酒席價目"]) {
            return true
        }
        if containsAny(lower, ["每圍", "每席"]),
           !containsAny(lower, ["訂金", "尾款", "已付", "付款"]) {
            return true
        }
        if weddingKind(in: lower) != nil,
           containsAny(lower, ["未付", "尚欠", "請繳付", "須繳付",
                               "到期未付"]),
           !containsAny(lower, ["訂金"]) {
            return true
        }
        return false
    }

    /// Round26：育兒預算／報價／未付託嬰陪月費係未俾嘅
    /// 錢，唔係支出；生育津貼申請／審批／預計發放係未到
    /// 嘅錢，唔係收入。以前「月子中心報價 HKD 80,000」
    /// 「生育津貼預計發放 HKD 20,000」會提早入帳，真俾錢／
    /// 真入賬嗰陣再入一次，雙重計算。明細同時寫明訂金／
    /// 按金嗰陣唔入呢度（入帳訂金嗰筆）；已有明確完成
    /// 字眼嗰陣 caller 唔適用。
    private static func isBabyNotice(_ lower: String) -> Bool {
        guard babyKind(in: lower) != nil else { return false }
        if containsAny(lower, ["預算", "報價", "套餐價", "價目",
                               "申請中", "審批中", "預計發放",
                               "將會發放", "待發放"]) {
            return true
        }
        if containsAny(lower, ["未付", "尚欠", "請繳付", "須繳付",
                               "到期未付"]),
           !containsAny(lower, ["訂金", "按金"]) {
            return true
        }
        return false
    }

    /// Round27：裝修預算／報價／合約總額／未付尾款期款
    /// 係未俾嘅錢，唔係支出；裝修津貼申請／審批／預計
    /// 發放係未到嘅錢，唔係收入。以前「裝修預算
    /// HKD 300,000」「裝修合約總額 HKD 300,000」會提早
    /// 入帳，真俾訂金嗰陣再入一次，雙重計算。明細同時
    /// 寫明訂金／尾款／期款嗰陣唔入總額判斷（入帳實際
    /// 俾咗嗰筆）；已有明確完成字眼嗰陣 caller 唔適用。
    private static func isRenovationNotice(_ lower: String) -> Bool {
        guard renovationKind(in: lower) != nil else { return false }
        if containsAny(lower, ["預算", "報價", "套餐價", "價目",
                               "申請中", "審批中", "預計發放",
                               "將會發放", "待發放"]) {
            return true
        }
        if containsAny(lower, ["合約總額", "工程總額", "裝修總額",
                               "合約價", "工程報價總額"]),
           !containsAny(lower, ["訂金", "尾款", "期款", "按金"]) {
            return true
        }
        if containsAny(lower, ["未付", "尚欠", "請繳付", "須繳付",
                               "到期未付"]),
           !containsAny(lower, ["訂金", "按金"]) {
            return true
        }
        return false
    }

    /// Round28：退休預算／儲蓄目標／年金報價係未俾嘅錢，
    /// 退休金／年金預計發放、強積金提取申請審批係未到嘅
    /// 錢，唔係收入／轉賬；以前「退休預算 HKD 3,000,000」
    /// 「強積金提取申請 HKD 500,000 審批中」會當轉賬＋
    /// 待確認入帳，真提取嗰陣再入一次，雙重計算。已有
    /// 明確完成字眼嗰陣 caller 唔適用，照常解析。
    private static func isRetirementNotice(_ lower: String) -> Bool {
        if containsAny(lower, ["退休預算", "退休儲蓄目標",
                               "退休目標金額", "年金報價",
                               "年金計劃報價", "退休金預計",
                               "預計退休金", "預計年金"]) {
            return true
        }
        guard retirementKind(in: lower) != nil else { return false }
        if containsAny(lower, ["預算", "報價", "套餐價", "價目",
                               "申請中", "審批中", "提取申請",
                               "預計發放", "將會發放", "待發放",
                               "預計派發", "將會派發"]) {
            return true
        }
        if containsAny(lower, ["未付", "尚欠", "請繳付", "須繳付",
                               "到期未付"]) {
            return true
        }
        return false
    }

    /// Round29：緊急基金目標／預算／建議儲備係未存嘅錢，
    /// 緊急援助申請審批／預計發放係未到嘅錢，唔係轉賬／
    /// 收入；以前「緊急基金目標 HKD 180,000」會當轉賬＋
    /// 待確認入帳，真存入嗰陣再入一次，雙重計算。已有
    /// 明確完成字眼嗰陣 caller 唔適用，照常解析（明細
    /// 同時寫目標同已存入嗰筆，入帳存入嗰筆）。
    private static func isEmergencyFundNotice(_ lower: String) -> Bool {
        if containsAny(lower, ["緊急基金目標", "應急基金目標",
                               "緊急儲備目標", "應急儲備目標",
                               "緊急基金預算", "應急預算",
                               "建議緊急基金", "建議應急儲備",
                               "緊急基金建議金額", "應急錢目標",
                               "備用金目標", "emergency fund goal",
                               "emergency fund target"]) {
            return true
        }
        guard emergencyFundKind(in: lower) != nil else { return false }
        if containsAny(lower, ["預算", "目標金額", "儲蓄目標",
                               "申請中", "審批中", "援助申請",
                               "預計發放", "將會發放", "待發放",
                               "預計存入", "將會存入"]) {
            return true
        }
        return false
    }

    /// Round30：私人／稅務／學生貸款、結餘轉戶批核／
    /// 放款通知——貸款額唔係收入亦唔係支出（同按揭／
    /// 裝修貸款批核一致）。有明確供款扣賬字眼（已扣賬／
    /// 已還款／還款成功）嗰陣唔算，照常解析；淨係寫
    /// 每月還款金額嘅還款表照忽略，唔提早入帳。
    private static func isDebtLoanApprovalNotice(_ lower: String) -> Bool {
        containsAny(lower, ["私人貸款", "個人貸款", "稅務貸款",
                            "學生貸款", "借貸", "結餘轉戶",
                            "personal loan", "student loan",
                            // Overnight round30：英文通用寫法
                            // 「Your loan application is approved.
                            // Loan amount HKD 200,000」以前當支出
                            // 入帳爆數（中文私人貸款批核一早擋到）。
                            "loan application"])
            && containsAny(lower, ["已批核", "批核通知", "成功批核",
                                   "貸款批核", "已批出", "批出貸款",
                                   "貸款放款", "已放款", "放款通知",
                                   "貸款額", "loan approved",
                                   "application approved",
                                   "is approved", "drawdown"])
            && !containsAny(lower, ["已扣賬", "已扣款", "已還款",
                                    "還款成功", "已繳付", "付款成功",
                                    "repayment successful"])
    }

    /// Round30：卡數／貸款供款到期、未繳、還款日提醒
    /// 係未俾嘅錢，唔係支出／轉賬；以前「私人貸款供款
    /// HKD 5,000 未繳」「卡數到期 HKD 8,000」會提早入帳，
    /// 真還款嗰陣再入一次，雙重計算。要有債務字眼＋
    /// 到期／未繳／請還款字眼先算，裸簡寫「還卡數
    /// HKD 5,000／私人貸款還款 HKD 5,000」照入帳；已有
    /// 明確完成字眼嗰陣 caller 唔適用，照常解析。
    /// 尚欠／結欠快照唔入呢度（純結餘判斷處理，明細
    /// 同時寫尚欠同已扣賬還款照入還款嗰筆）。
    private static func isDebtNotice(_ lower: String) -> Bool {
        guard debtKind(in: lower) != nil
            || containsAny(lower, ["還款日", "貸款供款", "卡數到期"])
        else { return false }
        if containsAny(lower, ["未繳", "尚未繳付", "未還款",
                               "逾期未還", "請還款", "請於到期日",
                               "還款日提醒", "到期還款", "卡數到期",
                               "供款到期", "還款到期",
                               "payment reminder",
                               "repayment reminder"]) {
            return true
        }
        if containsAny(lower, ["到期", "請繳付", "須繳付",
                               "繳付期限"]),
           containsAny(lower, ["卡數", "貸款", "分期", "供款",
                               "還款"]) {
            return true
        }
        return false
    }

    /// Round31：慈善捐款簡寫入面嘅「立即／參加」可能係
    /// 月捐登記確認，唔係推廣文案。推廣訊號少過兩組先
    /// 豁免，勸捐推廣（多組訊號）照忽略。
    private static func isCharityShorthand(_ lower: String) -> Bool {
        charityKind(in: lower) != nil && promoSignalCount(lower) < 2
    }

    /// Round31：籌款目標／勸捐呼籲／累計捐款快照／捐款
    /// 收據／配對捐款／月捐設立登記係未俾或者已入過帳嘅
    /// 錢，唔係今次交易；以前「籌款目標 HKD 1,000,000」
    /// 「請捐款 HKD 500 賑災」「累計捐款 HKD 5,000」會當
    /// 支出／轉賬入帳，真捐嗰陣再入一次雙重計算。已有
    /// 明確完成字眼（已扣賬／已捐款…）嗰陣 caller 唔
    /// 適用，明細同時寫目標同已扣賬照入扣賬嗰筆。
    private static func isCharityNotice(_ lower: String) -> Bool {
        if containsAny(lower, ["捐贈物資", "物資捐贈"]),
           containsAny(lower, ["價值", "估值"]) {
            return true
        }
        guard charityKind(in: lower) != nil
            || containsAny(lower, ["籌款目標", "捐款目標",
                                   "勸捐", "配對捐款"])
        else { return false }
        if containsAny(lower, ["籌款目標", "捐款目標", "目標金額",
                               "勸捐", "呼籲捐款", "捐款呼籲",
                               "請捐款", "誠邀捐款", "誠邀參加",
                               "累計捐款", "捐款總額", "年度捐款總額",
                               "累計善款", "捐款收據", "收據編號",
                               "配對捐款", "捐款配對", "設立月捐",
                               "月捐登記", "登記月捐", "捐款申請",
                               "助養申請", "捐款扣稅上限",
                               "fundraising target",
                               "donation target", "please donate",
                               "donation receipt"]) {
            return true
        }
        return false
    }

    /// Round32：廣告收益簡寫入面嘅「廣告」係收入名本身，
    /// 唔係推廣文案。推廣訊號少過兩組先豁免，真推廣
    /// （多組訊號）照忽略。
    private static func isSideHustleShorthand(_ lower: String) -> Bool {
        sideHustleKind(in: lower) != nil && promoSignalCount(lower) < 2
    }

    /// Round32：副業收入目標／預計收益／待收款／上架售價／
    /// 累計副業收入／檔租未繳係未收未俾或者已入過帳嘅錢，
    /// 唔係今次交易；以前「副業收入目標 HKD 100,000」
    /// 「預計廣告收益 HKD 5,000」「Carousell 上架售價
    /// HKD 800」會當收入入帳，真收款嗰陣再入一次雙重計算。
    /// 已有明確完成字眼（已入賬／已賣出…）嗰陣 caller 唔
    /// 適用，明細同時寫目標同已入賬照入入賬嗰筆。
    private static func isSideHustleNotice(_ lower: String) -> Bool {
        guard sideHustleKind(in: lower) != nil
            || containsAny(lower, ["副業目標", "預計收益",
                                   "上架售價", "放售價"])
        else { return false }
        if containsAny(lower, ["副業收入目標", "副業目標",
                               "目標金額", "預計副業收入",
                               "預計收益", "預計廣告收益",
                               "待收款", "未收款", "尚未收款",
                               "上架售價", "放售價", "標價出售",
                               "累計副業收入", "副業收入總額",
                               "檔租未繳", "檔租到期", "請繳付檔租",
                               "side hustle goal",
                               "expected revenue"]) {
            return true
        }
        return false
    }

    /// Round33：租約登記費簡寫入面嘅「登記」係開支名
    /// 本身，唔係推廣文案。推廣訊號少過兩組先豁免，搬屋
    /// 優惠推廣（多組訊號）照忽略。
    private static func isMovingShorthand(_ lower: String) -> Bool {
        movingKind(in: lower) != nil && promoSignalCount(lower) < 2
    }

    /// Round33：搬屋預算／報價／預計搬屋費／按金未退／
    /// 倉租未繳／累計搬屋開支係未俾未退或者已入過帳嘅
    /// 錢，唔係今次交易；以前「搬屋預算 HKD 50,000」
    /// 「搬屋報價 HKD 8,000」「按金未退 HKD 30,000」會當
    /// 支出／收入入帳，真俾真退嗰陣再入一次雙重計算。
    /// 已有明確完成字眼（已付款／已退按金…）嗰陣 caller
    /// 唔適用，明細同時寫預算同已付款照入付款嗰筆。
    private static func isMovingNotice(_ lower: String) -> Bool {
        guard movingKind(in: lower) != nil
            || containsAny(lower, ["搬屋預算", "搬屋報價",
                                   "預計搬屋", "待退按金"])
        else { return false }
        if containsAny(lower, ["搬屋預算", "搬屋開支預算",
                               "搬屋報價", "報價單",
                               "預計搬屋費", "預計搬屋開支",
                               "按金未退", "待退按金",
                               "尚未退回按金", "按金待退",
                               "倉租未繳", "倉租到期",
                               "請繳付倉租", "搬屋費未繳",
                               "累計搬屋開支", "搬屋開支總額",
                               "moving quote", "moving budget",
                               "deposit pending"]) {
            return true
        }
        return false
    }


    /// Round34：移民申請費簡寫入面嘅「申請」係開支名
    /// 本身，唔係推廣文案。推廣訊號少過兩組先豁免，移民
    /// 優惠推廣（多組訊號）照忽略。
    private static func isImmigrationShorthand(_ lower: String) -> Bool {
        immigrationKind(in: lower) != nil && promoSignalCount(lower) < 2
    }

    /// Round34：移民預算／報價／預計移民費／簽證申請審批
    /// 中／投資移民投資額要求／資金證明存款要求／累計
    /// 移民開支係未俾或者已入過帳嘅錢，唔係今次交易；
    /// 以前「移民預算 HKD 500,000」「投資移民投資額要求
    /// HKD 30,000,000」「簽證申請審批中 HKD 15,000」會當
    /// 支出入帳，真俾嗰陣再入一次雙重計算。已有明確
    /// 完成字眼（已付款／已繳付…）嗰陣 caller 唔適用，
    /// 明細同時寫預算同已付款照入付款嗰筆。
    private static func isImmigrationNotice(_ lower: String) -> Bool {
        guard immigrationKind(in: lower) != nil
            || containsAny(lower, ["移民預算", "移民報價",
                                   "預計移民", "投資額要求",
                                   "資金證明", "存款要求"])
        else { return false }
        if containsAny(lower, ["移民預算", "移民開支預算",
                               "移民報價", "報價單",
                               "預計移民費", "預計移民開支",
                               "簽證申請審批", "申請審批中",
                               "簽證未批", "尚未批出簽證",
                               "簽證費未繳", "移民費未繳",
                               "投資額要求", "資金證明要求",
                               "存款要求", "移民存款要求",
                               "累計移民開支", "移民開支總額",
                               "immigration quote",
                               "immigration budget",
                               "visa pending"]) {
            return true
        }
        return false
    }

    /// Round35：社區照顧券／院舍申請簡寫入面嘅「申請」
    /// 係開支名本身，唔係推廣文案。推廣訊號少過兩組先
    /// 豁免，長者優惠推廣（多組訊號）照忽略。
    private static func isElderlyCareShorthand(_ lower: String) -> Bool {
        elderlyCareKind(in: lower) != nil && promoSignalCount(lower) < 2
    }

    /// Round35：護老預算／院舍報價／預計院舍費／輪候
    /// 宿位／安老服務統一評估／暫託申請審批中／院舍
    /// 月費未繳／累計護老開支係未俾或者已入過帳嘅錢，
    /// 唔係今次交易；以前「院舍預算 HKD 200,000」
    /// 「輪候宿位 HKD 12,000」「累計護老開支 HKD
    /// 150,000」會當支出入帳，真俾嗰陣再入一次雙重
    /// 計算。已有明確完成字眼（已付款／已繳付…）嗰陣
    /// caller 唔適用，明細同時寫預算同已付款照入付款
    /// 嗰筆。
    private static func isElderlyCareNotice(_ lower: String) -> Bool {
        guard elderlyCareKind(in: lower) != nil
            || containsAny(lower, ["護老預算", "院舍預算",
                                   "預計院舍", "輪候宿位",
                                   "統一評估", "長者咭優惠",
                                   "暫託申請", "社區照顧券申請"])
        else { return false }
        if containsAny(lower, ["護老預算", "護老開支預算",
                               "長者照顧預算", "院舍預算",
                               "院舍報價", "報價單",
                               "預計院舍費", "預計院舍月費",
                               "預計護老開支",
                               "輪候宿位", "宿位輪候",
                               "安老服務統一評估", "統一評估結果",
                               "暫託申請審批", "申請審批中",
                               "社區照顧券申請審批",
                               "院舍月費未繳", "護老費未繳",
                               "暫託費未繳",
                               "累計護老開支", "護老開支總額",
                               "累計院舍開支",
                               "elderly care budget",
                               "care home quote",
                               "respite pending"]) {
            return true
        }
        return false
    }


    /// Round36：外傭簽證申請／僱傭中心登記簡寫入面嘅
    /// 「申請／登記」係開支名本身，唔係推廣文案。推廣
    /// 訊號少過兩組先豁免，中介優惠推廣（多組訊號）
    /// 照忽略。
    private static func isDomesticHelperShorthand(_ lower: String) -> Bool {
        domesticHelperKind(in: lower) != nil && promoSignalCount(lower) < 2
    }

    /// Round36：外傭預算／中介報價／預計外傭開支／簽證
    /// 申請審批中／姐姐未到埗／外傭月薪未付／累計外傭
    /// 開支係未俾或者已入過帳嘅錢，唔係今次交易；以前
    /// 「外傭預算 HKD 80,000」「外傭中介報價 HKD 15,000」
    /// 「累計外傭開支 HKD 60,000」會當支出入帳，真俾
    /// 嗰陣再入一次雙重計算。已有明確完成字眼（已付款／
    /// 已繳付…）嗰陣 caller 唔適用，明細同時寫預算同
    /// 已付款照入付款嗰筆。
    private static func isDomesticHelperNotice(_ lower: String) -> Bool {
        guard domesticHelperKind(in: lower) != nil
            || containsAny(lower, ["外傭預算", "家傭預算",
                                   "預計外傭", "外傭中介報價",
                                   "僱傭中心報價", "外傭未到埗"])
        else { return false }
        if containsAny(lower, ["外傭預算", "外傭開支預算",
                               "家傭預算", "預計外傭開支",
                               "預計外傭費", "外傭中介報價",
                               "僱傭中心報價", "中介報價單",
                               "外傭簽證申請審批", "申請審批中",
                               "外傭簽證未批", "簽證未批出",
                               "外傭未到埗", "姐姐未到埗",
                               "外傭月薪未付", "外傭月薪未繳",
                               "外傭費未繳", "中介費未繳",
                               "累計外傭開支", "外傭開支總額",
                               "累計家傭開支",
                               // Round37 compile sweep 修
                               // Round36：月薪預算／保險報價／
                               // 保險費未繳以前提早入帳。
                               "外傭月薪預算", "家傭月薪預算",
                               "外傭保險報價", "外傭機票預算",
                               "外傭保險費未繳",
                               "外傭中介費未付",
                               "累計外傭月薪",
                               "domestic helper budget",
                               "maid agency quote",
                               "helper visa pending"]) {
            return true
        }
        return false
    }

    /// Round37：入學申請費／學校債券登記費／朗誦節參
    /// 加費簡寫入面嘅「申請／登記／參加」係開支名本
    /// 身，唔係推廣文案。只認呢三個字眼嘅學校簡寫，
    /// 補習社優惠唔入呢度；推廣訊號少過兩組先豁免。
    private static func isSchoolShorthand(_ lower: String) -> Bool {
        schoolKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加"])
            && promoSignalCount(lower) < 2
    }

    /// Round37：學校預算／預計學費／入學申請審批中／
    /// 學生津貼申請審批中／學費未繳／學費減免額／累計
    /// 學校開支係未俾未收或者已入過帳嘅錢，唔係今次
    /// 交易；以前「學校預算 HKD 100,000」「學費未繳
    /// HKD 4,500」「累計學校開支 HKD 60,000」會當支
    /// 出入帳，真俾嗰陣再入一次雙重計算。已有明確完
    /// 成字眼（已付款／已入賬…）嗰陣 caller 唔適用，
    /// 明細同時寫預算同已付款照入付款嗰筆。
    private static func isSchoolNotice(_ lower: String) -> Bool {
        guard schoolKind(in: lower) != nil
            || containsAny(lower, ["學校預算", "學費預算",
                                   "預計學費", "預計學校",
                                   "學費減免", "學生津貼申請",
                                   "入學申請審批"])
        else { return false }
        if containsAny(lower, ["學校預算", "學校開支預算",
                               "學費預算", "預計學費",
                               "預計學校開支", "預計學校費",
                               "入學申請審批", "學位申請審批",
                               "申請審批中",
                               "學生津貼申請審批",
                               "學生資助審批", "獎學金申請審批",
                               "持續進修基金申請審批",
                               "學費未繳", "學校雜費未繳",
                               "學校費未繳", "留位費未繳",
                               "校巴費未繳", "午膳費未繳",
                               "學費減免", "減免額",
                               "累計學校開支", "學校開支總額",
                               "累計學費", "學費總額",
                               // Round38 compile sweep 修
                               // Round37：雜費／債券預算、學費
                               // 報價、家教會費／訂飯費未繳、
                               // 津貼獎學金申請中以前提早入帳。
                               "學校雜費預算", "學校債券預算",
                               "校巴費預算", "學費報價",
                               "學校報價", "累計學校雜費",
                               "家教會費未繳", "訂飯費未繳",
                               "學校債券未繳",
                               "學生津貼申請中", "獎學金申請中",
                               "學生資助申請中",
                               "持續進修基金申請中",
                               "入學申請未批", "學生津貼未批",
                               "school budget",
                               "tuition pending"]) {
            return true
        }
        return false
    }

    /// Round38：死亡登記費／龕位申請費簡寫入面嘅
    /// 「登記／申請」係開支名本身，唔係推廣文案。只認
    /// 呢兩個字眼嘅喪禮簡寫，殯儀優惠唔入呢度；推廣
    /// 訊號少過兩組先豁免。
    private static func isFuneralShorthand(_ lower: String) -> Bool {
        funeralKind(in: lower) != nil
            && containsAny(lower, ["登記", "申請", "參加"])
            && promoSignalCount(lower) < 2
    }

    /// Round38：喪禮預算／殯儀報價／預計喪禮開支／殮
    /// 葬費津貼申請審批中／殯儀費未繳／累計喪禮開支
    /// 係未俾未收或者已入過帳嘅錢，唔係今次交易；以
    /// 前「喪禮預算 HKD 80,000」「殯儀費未繳 HKD
    /// 30,000」「累計喪禮開支 HKD 60,000」會當支出
    /// 入帳，真俾嗰陣再入一次雙重計算。已有明確完成
    /// 字眼（已付款／已入賬…）嗰陣 caller 唔適用，明
    /// 細同時寫預算同已付款照入付款嗰筆。
    private static func isFuneralNotice(_ lower: String) -> Bool {
        guard funeralKind(in: lower) != nil
            || containsAny(lower, funeralSalaryKeywords)
            || containsAny(lower, ["喪禮預算", "殯儀預算",
                                   "預計喪禮", "預計殯儀",
                                   "殯儀報價", "殮葬費津貼申請",
                                   "恩恤金申請", "撫恤金申請"])
        else { return false }
        if containsAny(lower, ["喪禮預算", "喪禮開支預算",
                               "殯儀預算", "預計喪禮開支",
                               "預計殯儀費", "預計喪禮費",
                               "殯儀報價", "殯儀館報價",
                               "喪禮報價", "龕位報價",
                               "殮葬費津貼申請審批",
                               "喪葬津貼申請審批",
                               "申請審批中",
                               "殯儀費未繳", "喪禮費未繳",
                               "龕位費未繳", "墓地費未繳",
                               "殯儀費未付", "喪禮費未付",
                               "累計喪禮開支", "喪禮開支總額",
                               "累計殯儀開支", "殯儀開支總額",
                               "殯儀費預算", "喪禮費報價",
                               "花圈費未繳", "殮葬費津貼申請中",
                               "喪葬津貼申請中", "累計殯儀費",
                               // Round39 compile sweep：龕位／
                               // 墓地／花圈／喪宴預算報價未繳
                               // 待繳、殮葬補助／恩恤金申請中、
                               // 累計帛金以前提早入帳雙重計算。
                               "龕位費預算", "墓地費預算",
                               "花圈費預算", "喪宴預算",
                               "帛金預算", "預計龕位費",
                               "預計帛金", "墓地報價",
                               "花圈報價", "喪宴報價",
                               "龕位費未付", "墓地費未付",
                               "花圈費未付", "喪宴未繳",
                               "殯儀費待繳", "喪禮費待繳",
                               "龕位費待繳",
                               "殮葬補助申請中",
                               "殮葬補助申請審批",
                               "恩恤金申請中",
                               "恩恤金申請審批",
                               "撫恤金申請中",
                               "累計帛金", "累計龕位費",
                               "累計花圈費",
                               "funeral budget",
                               "funeral quote"]) {
            return true
        }
        return false
    }


    /// Round39：法律援助申請費／法庭登記簡寫入面嘅
    /// 「申請／登記」係開支名本身，唔係推廣文案。只認
    /// 呢啲字眼嘅法律簡寫，律師優惠唔入呢度；推廣訊
    /// 號少過兩組先豁免。
    private static func isLegalShorthand(_ lower: String) -> Bool {
        legalKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加"])
            && promoSignalCount(lower) < 2
    }

    /// Round39：法律預算／律師報價／預計律師費／法援申
    /// 請審批中／律師費未繳／索償金額／累計法律開支係
    /// 未俾未收或者已入過帳嘅錢，唔係今次交易；以前
    /// 「法律預算 HKD 100,000」「律師費未繳 HKD
    /// 20,000」「索償金額 HKD 500,000」會當支出／收入
    /// 入帳，真俾真收嗰陣再入一次雙重計算。已有明確
    /// 完成字眼（已付款／已入賬…）嗰陣 caller 唔適
    /// 用，明細同時寫預算同已付款照入付款嗰筆。
    private static func isLegalNotice(_ lower: String) -> Bool {
        guard legalKind(in: lower) != nil
            || containsAny(lower, ["法律預算", "律師預算",
                                   "預計律師", "預計法律",
                                   "律師報價", "法律報價",
                                   "法援申請", "索償金額",
                                   "申索金額", "追討金額"])
        else { return false }
        if containsAny(lower, ["法律預算", "法律開支預算",
                               "律師費預算", "訴訟預算",
                               "預計律師費", "預計法律費用",
                               "預計法律開支", "預計訴訟費",
                               "律師報價", "律師費報價",
                               "法律服務報價", "訴訟報價",
                               "法律援助申請審批",
                               "法援申請審批", "申請審批中",
                               "法援申請中", "法律援助申請中",
                               "律師費未繳", "律師費未付",
                               "訴訟費未繳", "法庭費未繳",
                               "法庭罰款未繳", "罰款未繳",
                               "調解費未繳", "仲裁費未繳",
                               "法律費用未繳", "法援分擔費未繳",
                               "索償金額", "申索金額",
                               "追討金額", "訴訟索償",
                               "預計賠償金", "賠償金申請審批",
                               "和解金未收", "賠償金未收",
                               "待收賠償金",
                               "累計法律開支", "法律開支總額",
                               "累計律師費", "律師費總額",
                               "累計訴訟費", "訴訟費總額",
                               // Round40 compile sweep：待繳／
                               // 未付／預算報價／申請中／累計
                               // 通知以前提早入帳雙重計算（跟
                               // 喪禮待繳 sweep 一致）。
                               "律師費待繳", "訴訟費待繳",
                               "法庭費待繳", "調解費待繳",
                               "仲裁費待繳", "法援分擔費待繳",
                               "訴訟費未付", "法庭費未付",
                               "調解費未付", "仲裁費未付",
                               "訴訟費預算", "調解費預算",
                               "仲裁費預算", "法庭費預算",
                               "法律諮詢預算", "遺囑費預算",
                               "調解費報價", "仲裁費報價",
                               "法庭費報價", "遺囑費報價",
                               "法律諮詢報價",
                               "賠償金申請中", "和解金申請中",
                               "保釋金申請中", "遺產承辦申請中",
                               "法援分擔費申請中",
                               "累計賠償金", "累計和解金",
                               "累計調解費", "累計仲裁費",
                               "累計法庭費", "累計法律費用",
                               "預計調解費", "預計仲裁費",
                               "預計法庭費", "待收和解金",
                               "legal budget", "legal quote",
                               "lawyer quote"]) {
            return true
        }
        return false
    }

    /// Round40：投保申請費／保險登記費簡寫入面嘅
    /// 「申請／登記」係開支名本身，唔係推廣文案。只認
    /// 呢啲字眼嘅保險簡寫，保險優惠唔入呢度；推廣訊
    /// 號少過兩組先豁免。
    private static func isInsuranceShorthand(_ lower: String) -> Bool {
        insuranceKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加"])
            && promoSignalCount(lower) < 2
    }

    /// Round40：保險預算／保費報價／預計保費／投保核
    /// 保審批中／索償理賠審批中／保費未繳／續保通知／
    /// 保額保障額／現金退保價值／索償理賠金額／累計保
    /// 費／預計紅利係未俾未收或者資產快照，唔係今次
    /// 交易；以前「保額 HKD 1,000,000」「保費報價
    /// HKD 12,000」「索償金額 HKD 50,000」會當支出／
    /// 收入入帳爆數，真俾真收嗰陣再入一次雙重計算。
    /// 已有明確完成字眼（已扣賬／已入賬…）嗰陣 caller
    /// 唔適用，明細同時寫保額同已扣賬保費照入保費嗰
    /// 筆（金額計分保額標籤扣分）。
    private static func isInsuranceNotice(_ lower: String) -> Bool {
        guard insuranceKind(in: lower) != nil
            || containsAny(lower, ["保險預算", "保費預算",
                                   "預計保費", "保險報價",
                                   "保費報價", "保額",
                                   "保障額", "現金價值",
                                   "退保價值", "保單價值",
                                   "索償金額", "理賠金額",
                                   "累計保費", "預計紅利",
                                   // Round41：累計／預計／待收
                                   // 賠償同理賠核保申請中冇保
                                   // 險名詞，insuranceKind 認唔
                                   // 到，要喺入口另外認。
                                   "累計賠償", "累計理賠",
                                   "預計賠償", "預計理賠",
                                   "待收賠償", "待收理賠",
                                   "理賠申請中", "核保申請中",
                                   // CI355：投保／索償／理賠申請
                                   // 審批中 guard 要自己認，唔好
                                   // 俾 insuranceKind nil 擋住。
                                   "投保申請審批中", "投保申請審批",
                                   "索償申請審批中", "索償申請審批",
                                   "索償申請已提交", "理賠申請已提交",
                                   "理賠審批中", "理賠申請審批",
                                   "申請審批中", "核保審批"])
        else { return false }
        if containsAny(lower, ["保險預算", "保險開支預算",
                               "保費預算", "預計保費",
                               "預計保險費", "預計續保費",
                               "保險報價", "保費報價",
                               "投保申請審批", "投保申請中",
                               "核保審批", "核保中",
                               "索償申請審批", "索償申請中",
                               "索償申請已提交", "理賠申請已提交",
                               "理賠申請審批", "理賠審批中",
                               "申請審批中",
                               "保費未繳", "保費未付",
                               "保險費未繳", "保險費未付",
                               "保費待繳", "續保通知",
                               // Round41 compile sweep 修
                               // Round40：逾期／待繳複合／
                               // 續保車保報價／理賠申請中／
                               // 累計預計待收賠償以前提早入帳。
                               "保費逾期", "逾期保費",
                               "保險費待繳", "待繳保費",
                               "待繳保險費", "保費未清",
                               "續保報價", "車保報價",
                               "外傭保險報價", "家傭保險報價",
                               "理賠申請中", "核保申請中",
                               "累計賠償", "累計理賠",
                               "預計賠償", "預計理賠",
                               "待收賠償", "待收理賠",
                               "待收保費退款", "續保預算",
                               "保險費預算",
                               "保費到期", "保險到期",
                               "續保提醒", "保費到期通知",
                               "索償金額", "理賠金額",
                               "保額", "投保額", "保障額",
                               "受保額", "保障金額",
                               "現金價值", "退保價值",
                               "保單價值", "累計保費",
                               "累計保險費", "預計紅利",
                               "紅利預計", "預計滿期金",
                               "滿期預計", "預計退保金",
                               "insurance quote",
                               "premium quote", "premium due",
                               "renewal notice", "sum insured",
                               "cash value", "surrender value",
                               "claim amount",
                               "cumulative premium",
                               "insurance budget",
                               "premium budget",
                               "expected dividend"]) {
            return true
        }
        return false
    }

    /// Round41：健身登記費／馬拉松報名參加簡寫入面嘅
    /// 「登記／參加／報名」係開支名本身，唔係推廣文
    /// 案。只認呢啲字眼嘅健身簡寫，健身優惠唔入呢度；
    /// 推廣訊號少過兩組先豁免。
    private static func isFitnessShorthand(_ lower: String) -> Bool {
        fitnessKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加", "報名"])
            && promoSignalCount(lower) < 2
    }

    /// Round41：健身預算／會籍報價／預計月費／月費未
    /// 繳／續會通知／會籍到期／累計健身開支／馬拉松抽
    /// 籤／免費試玩試堂係未俾未收或者快照，唔係今次交
    /// 易；以前「健身預算 HKD 6,000」「會籍報價
    /// HKD 12,000」「免費試玩 HKD 480」會當支出入帳，
    /// 真俾錢嗰陣再入一次雙重計算。已有明確完成字眼
    /// （已扣賬／已付款…）嗰陣 caller 唔適用，明細同時
    /// 寫預算同實付月費照入實付嗰筆（金額計分預算標籤
    /// 扣分）。試堂費（俾錢試堂）唔入呢度，照支出。
    private static func isFitnessNotice(_ lower: String) -> Bool {
        guard fitnessKind(in: lower) != nil
            || containsAny(lower, ["健身預算", "運動預算",
                                   "瑜伽預算", "預計健身",
                                   "健身報價", "會籍報價",
                                   "累計健身", "免費試玩",
                                   "免費試堂", "免費體驗",
                                   "會費未繳", "續會通知",
                                   "會籍到期", "馬拉松抽籤",
                                   "渣馬抽籤",
                                   // Round42 sweep 入口：
                                   // 會費待繳／續會報價冇健
                                   // 身名詞，fitnessKind 認
                                   // 唔到，要另外認。
                                   "會費待繳", "待繳會費",
                                   "續會報價", "會費逾期",
                                   "場地租用報價",
                                   "運動報價",
                                   "待收會籍退款",
                                   "待收健身退款",
                                   // Round43 compile sweep
                                   // 修 Round42：會費未清／
                                   // 逾期會費／續會提醒／賽
                                   // 事抽籤／會籍總額等複合
                                   // 詞冇健身名詞，
                                   // fitnessKind 認唔到，入
                                   // 口漏咗會提早入帳。
                                   "會費未清", "逾期會費",
                                   "續會提醒", "賽事抽籤",
                                   "場地租用申請審批",
                                   "會籍總額",
                                   "預繳會費總額",
                                   "membership quote",
                                   "membership due",
                                   "renewal notice"])
        else { return false }
        if containsAny(lower, ["健身預算", "健身開支預算",
                               "運動預算", "運動開支預算",
                               "瑜伽預算", "預計健身費",
                               "預計健身開支", "預計月費",
                               "預計會籍費", "健身報價",
                               "會籍報價", "健身月費報價",
                               "瑜伽報價", "私人教練報價",
                               "健身月費未繳", "健身月費未付",
                               "健身費未繳", "會費未繳",
                               "會籍費未繳", "健身月費待繳",
                               // Round42 compile sweep 修
                               // Round41：逾期／待繳／未
                               // 清／續會報價／退款申請
                               // 中／待收退款以前提早入
                               // 帳雙重計算（跟 Round41
                               // 保險逾期待繳修法一致）。
                               "健身月費逾期", "逾期健身月費",
                               "健身費逾期", "會費逾期",
                               "逾期會費", "健身月費未清",
                               "會費未清", "健身費未清",
                               "健身費待繳", "會費待繳",
                               "待繳健身月費", "待繳會費",
                               "待繳健身費", "續會報價",
                               "場地租用報價", "運動報價",
                               "健身退款申請中",
                               "會籍退款申請中",
                               "馬拉松報名申請中",
                               "待收健身退款",
                               "待收會籍退款",
                               "累計瑜伽開支",
                               "預計瑜伽費",
                               "續會通知", "會籍到期",
                               "健身會籍到期", "續會提醒",
                               "場地租用申請審批",
                               "馬拉松報名審批", "馬拉松抽籤",
                               "渣馬抽籤", "賽事抽籤",
                               "累計健身開支", "健身開支總額",
                               "累計運動開支", "運動開支總額",
                               "會籍總額", "預繳會費總額",
                               "免費試玩", "免費試堂",
                               "免費體驗", "free trial",
                               "gym budget", "fitness budget",
                               "membership quote",
                               "membership due",
                               "renewal notice",
                               "cumulative gym",
                               "cumulative fitness"]) {
            return true
        }
        return false
    }

    /// Round42：工作坊登記費／興趣堂報名／營地申請簡
    /// 寫入面嘅「登記／報名／申請」係開支名本身，唔係
    /// 推廣文案。只認呢啲字眼嘅興趣簡寫，興趣優惠唔入
    /// 呢度；推廣訊號少過兩組先豁免。
    private static func isHobbyShorthand(_ lower: String) -> Bool {
        hobbyKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加", "報名"])
            && promoSignalCount(lower) < 2
    }

    /// Round42：興趣預算／工作坊報價／預計堂費／工作
    /// 坊未繳／營地抽籤／累計興趣開支／免費工作坊係未
    /// 俾未收或者快照，唔係今次交易；以前「興趣預算
    /// HKD 6,000」「工作坊報價 HKD 680」「免費工作坊
    /// HKD 680」會當支出入帳，真俾錢嗰陣再入一次雙重
    /// 計算。已有明確完成字眼（已扣賬／已付款…）嗰陣
    /// caller 唔適用，明細同時寫預算同實付堂費照入實
    /// 付嗰筆（金額計分預算標籤扣分）。
    private static func isHobbyNotice(_ lower: String) -> Bool {
        guard hobbyKind(in: lower) != nil
            || containsAny(lower, ["興趣預算", "預計興趣",
                                   "工作坊報價", "累計興趣",
                                   "免費工作坊", "免費興趣堂",
                                   "工作坊未繳", "營地抽籤",
                                   "門票抽籤",
                                   // Round43 compile sweep
                                   // 修 Round42：預計堂費／
                                   // 興趣總額／英文預算報價
                                   // 冇興趣名詞，
                                   // hobbyKind 認唔到，入口
                                   // 漏咗會提早入帳。
                                   "預計堂費", "興趣總額",
                                   "hobby budget",
                                   "workshop quote",
                                   "cumulative hobby"])
        else { return false }
        if containsAny(lower, ["興趣預算", "興趣開支預算",
                               "預計興趣費", "預計興趣開支",
                               "預計堂費", "工作坊報價",
                               "鋼琴堂報價", "興趣堂報價",
                               "工作坊未繳", "工作坊費未繳",
                               "興趣堂費未繳", "營地費未繳",
                               "營地抽籤", "門票抽籤",
                               "累計興趣開支", "興趣開支總額",
                               "累計工作坊開支", "興趣總額",
                               "免費工作坊", "免費興趣堂",
                               "免費體驗工作坊",
                               "hobby budget", "workshop quote",
                               "cumulative hobby"]) {
            return true
        }
        return false
    }

    /// Round43：餐廳登記費／訂枱參加簡寫入面嘅「登
    /// 記／參加／訂枱／訂座」係開支名本身，唔係推廣
    /// 文案。只認呢啲字眼嘅餐飲簡寫，餐飲優惠唔入呢
    /// 度；推廣訊號少過兩組先豁免。
    private static func isDiningShorthand(_ lower: String) -> Bool {
        diningKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "訂枱", "訂座"])
            && promoSignalCount(lower) < 2
    }

    /// Round43：餐飲預算／餐廳到會報價／預計餐費／餐
    /// 費未繳待繳逾期／訂枱未確認排隊等位／累計餐飲
    /// 開支／免費試食試飲／餐券食券未用到期／待收餐
    /// 飲退款係未俾未收或者快照，唔係今次交易；以前
    /// 「餐飲預算 HKD 6,000」「到會報價 HKD 8,800」
    /// 「免費試食 HKD 680」會當支出入帳，真俾錢嗰陣
    /// 再入一次雙重計算。已有明確完成字眼（已扣賬／
    /// 已付款…）嗰陣 caller 唔適用，明細同時寫預算同
    /// 實付餐費照入實付嗰筆（金額計分預算標籤扣分）。
    private static func isDiningNotice(_ lower: String) -> Bool {
        guard diningKind(in: lower) != nil
            || containsAny(lower, ["餐飲預算", "飲食預算",
                                   "外食預算", "餐費預算",
                                   "伙食預算", "預計餐費",
                                   "預計餐飲", "預計飲食",
                                   "餐廳報價", "到會報價",
                                   "盆菜報價", "宴會報價",
                                   "餐費未繳", "餐費未付",
                                   "餐費待繳", "餐費逾期",
                                   "訂枱未確認", "訂座未確認",
                                   "排隊等位", "等位通知",
                                   "累計餐飲", "累計飲食",
                                   "餐飲開支總額",
                                   "飲食開支總額", "免費試食",
                                   "免費餐飲", "免費外賣",
                                   "免費咖啡", "餐券未用",
                                   "食券未用", "餐飲券未用",
                                   "待收餐飲退款",
                                   "餐飲退款申請中",
                                   "外賣退款申請中",
                                   // Round44 compile sweep
                                   // 修 Round43：訂枱報價／
                                   // 免費試飲／退款申請中／
                                   // 待收退款／英文預算報價
                                   // 試食冇餐飲名詞，
                                   // diningKind 認唔到，入
                                   // 口漏咗會提早入帳。
                                   "訂枱報價", "免費試飲",
                                   "退款申請中", "待收退款",
                                   "food budget",
                                   "catering quote",
                                   "free tasting"])
        else { return false }
        if containsAny(lower, ["餐飲預算", "餐飲開支預算",
                               "飲食預算", "外食預算",
                               "餐費預算", "伙食預算",
                               "預計餐費", "預計餐飲開支",
                               "預計飲食開支", "預計伙食費",
                               "預計外食開支", "餐廳報價",
                               "到會報價", "盆菜報價",
                               "宴會報價", "火鍋報價",
                               "餐飲報價", "飲食報價",
                               "餐費報價", "訂枱報價",
                               "餐費未繳", "餐費未付",
                               "餐費待繳", "待繳餐費",
                               "餐費逾期", "逾期餐費",
                               "餐費未清", "訂枱未確認",
                               "訂座未確認", "排隊等位",
                               "等位通知", "累計餐飲開支",
                               "餐飲開支總額", "累計飲食開支",
                               "飲食開支總額", "累計外賣開支",
                               "累計餐費", "餐費總額",
                               "伙食總額", "免費試食",
                               "免費試飲", "免費餐飲",
                               "免費外賣", "免費咖啡",
                               "免費甜品", "免費點心",
                               "餐券未用", "食券未用",
                               "餐飲券未用", "餐券到期",
                               "食券到期", "待收餐飲退款",
                               "待收外賣退款",
                               "餐飲退款申請中",
                               "外賣退款申請中",
                               "退款申請中", "待收退款",
                               "dining budget", "food budget",
                               "restaurant quote",
                               "catering quote",
                               "free tasting",
                               "cumulative dining"]) {
            return true
        }
        return false
    }

    /// Round44：超市會員登記費／街市參加簡寫入面嘅
    /// 「登記／參加／申請」係開支名本身，唔係推廣文
    /// 案。只認呢啲字眼嘅買餸簡寫，超市優惠唔入呢
    /// 度；推廣訊號少過兩組先豁免。
    private static func isGroceryShorthand(_ lower: String) -> Bool {
        groceryKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "會員登記"])
            && promoSignalCount(lower) < 2
    }

    /// Round44：超市買餸預算／預計買餸／超市報價／買
    /// 餸未付掛賬未清／累計買餸超市開支／免費送貨門
    /// 檻／超市禮券未用到期／易賞錢積分印花未用／待
    /// 收超市退款係未俾未收或者快照，唔係今次交易；
    /// 以前「買餸預算 HKD 6,000」「免費送貨 HKD
    /// 500」「超市禮券未用 HKD 200」會當支出入帳，
    /// 真俾錢嗰陣再入一次雙重計算。已有明確完成字眼
    /// （已扣賬／已付款…）嗰陣 caller 唔適用，明細同
    /// 時寫預算同實付買餸照入實付嗰筆（金額計分預算
    /// 標籤扣分）。
    private static func isGroceryNotice(_ lower: String) -> Bool {
        guard groceryKind(in: lower) != nil
            || containsAny(lower, ["超市預算", "買餸預算",
                                   "街市預算", "預計買餸",
                                   "預計超市", "超市報價",
                                   "買餸報價", "街市報價",
                                   "買餸未付", "買餸未繳",
                                   "超市未付", "掛賬未清",
                                   "累計買餸", "累計超市",
                                   "超市開支總額",
                                   "買餸開支總額",
                                   "免費送貨", "送貨門檻",
                                   "超市禮券未用",
                                   "超市券未用",
                                   "易賞錢積分", "超市印花",
                                   "印花未用", "待收超市退款",
                                   "待收買餸退款",
                                   "超市退款申請中",
                                   "買餸退款申請中"])
        else { return false }
        if containsAny(lower, ["超市預算", "超市開支預算",
                               "買餸預算", "街市預算",
                               "預計買餸", "預計買餸開支",
                               "預計超市開支", "預計街市開支",
                               "超市報價", "買餸報價",
                               "街市報價", "菜檔報價",
                               "買餸未付", "買餸未繳",
                               "待繳買餸", "買餸逾期",
                               "超市未付", "掛賬未清",
                               "買餸掛賬", "累計買餸開支",
                               "買餸開支總額", "累計超市開支",
                               "超市開支總額", "累計街市開支",
                               "買餸總額", "超市總額",
                               "免費送貨", "送貨門檻",
                               "免費送貨門檻",
                               "超市禮券未用", "超市券未用",
                               "超市禮券到期", "超市券到期",
                               "易賞錢積分", "積分價值",
                               "超市印花", "印花未用",
                               "印花到期", "待收超市退款",
                               "待收買餸退款",
                               "超市退款申請中",
                               "買餸退款申請中",
                               "grocery budget",
                               "supermarket budget",
                               "supermarket quote",
                               "free delivery threshold",
                               "cumulative grocery",
                               "cumulative supermarket"]) {
            return true
        }
        return false
    }

    /// Round45：港鐵月票登記費／全月通參加簡寫入面嘅
    /// 「登記／參加／申請」係開支名本身，唔係推廣文
    /// 案。只認呢啲字眼嘅交通簡寫，車費優惠唔入呢
    /// 度；推廣訊號少過兩組先豁免。
    private static func isTransportShorthand(_ lower: String) -> Bool {
        transportKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "月票登記"])
            && promoSignalCount(lower) < 2
    }

    /// Round45：交通車費預算／預計車費／月票報價／車
    /// 費未付未繳逾期／累計交通車費開支／免費乘車／
    /// 月票未用到期／乘車積分／交通補貼未領取申請中
    /// ／待收車費退款係未俾未收或者快照，唔係今次交
    /// 易；以前「車費預算 HKD 1,000」「免費乘車 HKD
    /// 12」「交通補貼未領取 HKD 400」會當支出／收入
    /// 入帳，真俾錢真領取嗰陣再入一次雙重計算。已有
    /// 明確完成字眼（已扣賬／已付款…）嗰陣 caller 唔
    /// 適用，明細同時寫預算同實付車費照入實付嗰筆
    /// （金額計分預算標籤扣分）。
    private static func isTransportNotice(_ lower: String) -> Bool {
        guard transportKind(in: lower) != nil
            || containsAny(lower, ["交通預算", "車費預算",
                                   "乘車預算", "預計車費",
                                   "預計交通", "月票報價",
                                   "車費報價", "交通報價",
                                   "車費未付", "車費未繳",
                                   "交通費未付", "累計交通",
                                   "累計車費", "交通開支總額",
                                   "車費開支總額", "免費乘車",
                                   "免費車費", "月票未用",
                                   "乘車積分", "交通補貼未領取",
                                   "待領交通補貼",
                                   "交通補貼申請中",
                                   "待收車費退款",
                                   "車費退款申請中",
                                   "月票退款申請中",
                                   // Round46 sweep：補貼待領
                                   // 俾 salary 排除擋住
                                   // transportKind，guard
                                   // 要明列先入到通知判斷。
                                   "交通補貼待領",
                                   "待收交通補貼"])
        else { return false }
        if containsAny(lower, ["交通預算", "交通開支預算",
                               "車費預算", "乘車預算",
                               "預計車費", "預計交通開支",
                               "預計乘車開支", "月票報價",
                               "車費報價", "交通報價",
                               "全月通報價", "車費未付",
                               "車費未繳", "待繳車費",
                               "車費逾期", "逾期車費",
                               "交通費未付", "交通費未繳",
                               "累計交通開支", "交通開支總額",
                               "累計車費開支", "車費開支總額",
                               "累計乘車開支", "車費總額",
                               "交通總額", "免費乘車",
                               "免費車費", "免費巴士",
                               "免費港鐵", "月票未用",
                               "月票到期", "全月通未用",
                               "乘車積分", "積分價值",
                               "交通補貼未領取",
                               "待領交通補貼",
                               "交通補貼申請中",
                               "待收車費退款",
                               "待收月票退款",
                               "車費退款申請中",
                               "月票退款申請中",
                               // Round46 compile sweep 修
                               // Round45：待繳／未清／月票
                               // 未付逾期／申請中／補貼待領
                               // ／退款待收都係錢未郁，唔好
                               // 提早入帳雙重計算。
                               "車費待繳", "月票待繳",
                               "車費未清", "月票未清",
                               "月票未付", "月票未繳",
                               "月票逾期", "逾期月票",
                               "全月通未付", "全月通待繳",
                               "車費申請中", "月票申請中",
                               "交通補貼待領",
                               "待收交通補貼",
                               "車費退款待收",
                               "月票退款待收",
                               "transport budget",
                               "fare budget",
                               "monthly pass quote",
                               "free ride",
                               "cumulative transport",
                               "cumulative fare"]) {
            return true
        }
        return false
    }

    /// Round46：寬頻登記費／上台申請簡寫入面嘅「登
    /// 記／申請／參加」係開支名本身，唔係推廣文
    /// 案。只認呢啲字眼嘅水電簡寫，電費優惠唔入呢
    /// 度；推廣訊號少過兩組先豁免。
    private static func isUtilitiesShorthand(_ lower: String) -> Bool {
        utilitiesKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "寬頻登記", "上台申請"])
            && promoSignalCount(lower) < 2
    }

    /// Round46：水電預算／預計電費／寬頻報價／電費
    /// 未付未繳逾期／累計水電開支／免費寬頻／寬頻
    /// 未用到期／電費積分／電費補貼未領取申請中／
    /// 待收電費退款係未俾未收或者快照，唔係今次交
    /// 易；以前「電費預算 HKD 1,000」「電費未付
    /// HKD 456」「電費補貼未領取 HKD 1,000」會當支
    /// 出／收入入帳，真俾錢真領取嗰陣再入一次雙重
    /// 計算。已有明確完成字眼（已扣賬／已付款…）嗰
    /// 陣 caller 唔適用，明細同時寫預算同實付電費
    /// 照入實付嗰筆（金額計分預算標籤扣分）。
    private static func isUtilitiesNotice(_ lower: String) -> Bool {
        guard utilitiesKind(in: lower) != nil
            || containsAny(lower, ["水電預算", "電費預算",
                                   "寬頻預算", "預計電費",
                                   "預計水電", "寬頻報價",
                                   "電費報價", "水電報價",
                                   "電費未付", "電費未繳",
                                   "水費未付", "累計水電",
                                   "累計電費", "水電開支總額",
                                   "電費開支總額", "免費寬頻",
                                   "免費上網", "寬頻未用",
                                   "電費積分", "電費補貼未領取",
                                   "待領電費補貼",
                                   "電費補貼申請中",
                                   "待收電費退款",
                                   "電費退款申請中",
                                   "寬頻退款申請中",
                                   // Round47 sweep：補貼待
                                   // 領俾 salary 排除擋住
                                   // utilitiesKind，guard
                                   // 要明列先入到通知判斷。
                                   "電費補貼待領",
                                   "待收電費補貼",
                                   "水費補貼待領",
                                   "寬頻補貼待領"])
        else { return false }
        if containsAny(lower, ["水電預算", "水電開支預算",
                               "電費預算", "寬頻預算",
                               "預計電費", "預計水電開支",
                               "預計寬頻開支", "寬頻報價",
                               "電費報價", "水電報價",
                               "電話費報價", "電費未付",
                               "電費未繳", "待繳電費",
                               "電費逾期", "逾期電費",
                               "水費未付", "水費未繳",
                               "煤氣費未付", "寬頻未付",
                               "電話費未付", "累計水電開支",
                               "水電開支總額", "累計電費開支",
                               "電費開支總額", "電費總額",
                               "水電總額", "免費寬頻",
                               "免費上網", "免費電費",
                               "寬頻未用", "寬頻到期",
                               "電費積分", "積分價值",
                               "電費補貼未領取",
                               "待領電費補貼",
                               "電費補貼申請中",
                               "待收電費退款",
                               "待收寬頻退款",
                               "電費退款申請中",
                               "寬頻退款申請中",
                               // Round47 compile sweep 修
                               // Round46：待繳／未清／逾
                               // 期／未付未繳／申請中／
                               // 補貼待領／退款待收都係
                               // 錢未郁，唔好提早入帳雙
                               // 重計算（同 Round46 修車
                               // 費待繳一樣，之前淨係得
                               // 待繳電費／電費逾期）。
                               "電費待繳", "水費待繳",
                               "煤氣費待繳", "寬頻待繳",
                               "電話費待繳", "上網費待繳",
                               "電費未清", "水費未清",
                               "煤氣費未清", "寬頻未清",
                               "電話費未清", "上網費未清",
                               "水費逾期", "煤氣費逾期",
                               "寬頻逾期", "電話費逾期",
                               "上網費逾期", "逾期寬頻",
                               "上網費未付", "上網費未繳",
                               "寬頻未繳", "煤氣費未繳",
                               "電話費未繳", "手機月費未付",
                               "電費申請中", "水費申請中",
                               "寬頻申請中", "電話費申請中",
                               "電費補貼待領",
                               "待收電費補貼",
                               "水費補貼待領",
                               "寬頻補貼待領",
                               "電費退款待收",
                               "寬頻退款待收",
                               "水費退款待收",
                               "電話費退款待收",
                               "utilities budget",
                               "electricity budget",
                               "broadband quote",
                               "free broadband",
                               "cumulative utilities",
                               "cumulative electricity"]) {
            return true
        }
        return false
    }

    /// Round47：崇光會員登記費／購物登記簡寫入面嘅
    /// 「登記／申請／參加」係開支名本身，唔係推廣文
    /// 案。只認呢啲字眼嘅購物簡寫，購物優惠唔入呢
    /// 度；推廣訊號少過兩組先豁免。
    private static func isShoppingShorthand(_ lower: String) -> Bool {
        shoppingKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "會員登記",
                                   "購物登記"])
            && promoSignalCount(lower) < 2
    }

    /// Round47：購物預算／預計購物／累計購物開支／
    /// 免費購物／購物積分／購物車／訂單未付款／待收
    /// 購物退款係未俾未收或者快照，唔係今次交易；以
    /// 前「購物預算 HKD 2,000」「購物車 HKD 688」
    /// 會當支出入帳，真俾錢嗰陣再入一次雙重計算。
    /// 已有明確完成字眼（已扣賬／已付款…）嗰陣
    /// caller 唔適用，明細同時寫預算同實付購物照入
    /// 實付嗰筆（金額計分預算標籤扣分）。
    private static func isShoppingNotice(_ lower: String) -> Bool {
        guard shoppingKind(in: lower) != nil
            || containsAny(lower, ["購物預算", "網購預算",
                                   "服飾預算", "預計購物",
                                   "預計網購", "累計購物",
                                   "購物開支總額", "購物總額",
                                   "網購總額", "免費購物",
                                   "購物積分", "購物車",
                                   "訂單未付款", "未付款訂單",
                                   "訂單待付款", "待收購物退款",
                                   "購物退款申請中",
                                   "退貨申請中",
                                   // Round48 sweep：津貼
                                   // 待領俾 salary 排除擋
                                   // 住 shoppingKind，guard
                                   // 要明列先入到通知判斷。
                                   "購物津貼待領",
                                   "購物補貼待領",
                                   "待收購物津貼",
                                   // CI355：訂單待繳未清逾期／服飾
                                   // 津貼待領 guard 要自己認。
                                   "訂單待繳", "訂單未清",
                                   "訂單逾期", "服飾津貼待領",
                                   "網購待繳", "購物待繳",
                                   "網購未清", "購物未清",
                                   "網購逾期"])
        else { return false }
        if containsAny(lower, ["購物預算", "購物開支預算",
                               "網購預算", "服飾預算",
                               "預計購物", "預計網購",
                               "預計購物開支", "預計網購開支",
                               "累計購物開支", "購物開支總額",
                               "累計網購開支", "購物總額",
                               "網購總額", "免費購物",
                               "免費網購", "購物積分",
                               "積分價值", "購物車總額",
                               "購物車", "訂單未付款",
                               "未付款訂單", "訂單待付款",
                               "待收購物退款",
                               "待收網購退款",
                               "購物退款申請中",
                               "網購退款申請中",
                               "退貨申請中",
                               // Round48 compile sweep 修
                               // Round47：訂單待繳未清逾
                               // 期、退款退貨待收、津貼補
                               // 貼待領、服飾化妝品電器預
                               // 算累計都係錢未郁／快照，
                               // 唔好提早入帳雙重計算（之
                               // 前淨係得待收購物退款／訂
                               // 單未付款）。
                               "訂單待繳", "網購待繳",
                               "購物待繳", "訂單未清",
                               "網購未清", "購物未清",
                               "訂單逾期", "網購逾期",
                               "購物退款待收",
                               "網購退款待收",
                               "退貨待收", "退貨退款待收",
                               "購物津貼待領",
                               "購物補貼待領",
                               "待收購物津貼",
                               "服飾津貼待領",
                               "化妝品預算", "電器預算",
                               "累計服飾開支", "服飾總額",
                               "累計化妝品開支",
                               "化妝品總額",
                               "累計電器開支", "電器總額",
                               "shopping budget",
                               "online shopping budget",
                               "free shopping",
                               "shopping cart",
                               "cumulative shopping"]) {
            return true
        }
        return false
    }


    /// Round48：戲院會員登記／演唱會報名參加簡寫
    /// 入面嘅「登記／報名／參加」係開支名本身，唔
    /// 係推廣文案。只認呢啲字眼嘅娛樂簡寫，娛樂優
    /// 惠唔入呢度；推廣訊號少過兩組先豁免。
    private static func isEntertainmentShorthand(_ lower: String) -> Bool {
        entertainmentKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "會員登記",
                                   "演唱會登記"])
            && promoSignalCount(lower) < 2
    }

    /// Round48：娛樂預算／預計娛樂開支／累計娛樂
    /// 開支／免費門票／門票積分／待收戲院退款／演
    /// 唱會門票未付款係未俾未收或者快照，唔係今次
    /// 交易；以前「娛樂預算 HKD 1,000」「免費門票
    /// HKD 880」會當支出入帳，真俾錢嗰陣再入一次
    /// 雙重計算。已有明確完成字眼（已扣賬／已付款
    /// …）嗰陣 caller 唔適用，明細同時寫預算同實
    /// 付門票照入實付嗰筆（金額計分預算標籤扣
    /// 分）。
    private static func isEntertainmentNotice(_ lower: String) -> Bool {
        guard entertainmentKind(in: lower) != nil
            || containsAny(lower, ["娛樂預算", "戲飛預算",
                                   "演唱會預算", "預計娛樂",
                                   "累計娛樂", "娛樂開支總額",
                                   "娛樂總額", "免費門票",
                                   "免費戲飛", "門票積分",
                                   "門票未付款", "未付款門票",
                                   "待收戲院退款",
                                   "戲院退款申請中",
                                   "演唱會退款申請中",
                                   // Round49 sweep：津貼
                                   // 待領俾 salary 排除擋
                                   // 住 entertainmentKind，
                                   // guard 要明列先入到通
                                   // 知判斷。
                                   "娛樂津貼待領",
                                   "娛樂補貼待領",
                                   "待收娛樂津貼"])
        else { return false }
        if containsAny(lower, ["娛樂預算", "娛樂開支預算",
                               "戲飛預算", "演唱會預算",
                               "預計娛樂", "預計娛樂開支",
                               "預計戲飛開支",
                               "累計娛樂開支", "娛樂開支總額",
                               "累計戲飛開支", "娛樂總額",
                               "戲飛總額", "演唱會總額",
                               "免費門票", "免費戲飛",
                               "免費演唱會", "門票積分",
                               "積分價值", "門票未付款",
                               "未付款門票", "門票待付款",
                               "待收戲院退款",
                               "待收演唱會退款",
                               "戲院退款申請中",
                               "演唱會退款申請中",
                               "門票退款申請中",
                               // Round49 compile sweep
                               // 修 Round48：門票待繳
                               // 未清逾期、退款待收、
                               // 津貼補貼待領、課金主
                               // 題公園預算累計都係錢
                               // 未郁／快照，唔好提早
                               // 入帳雙重計算。
                               "門票待繳", "演唱會待繳",
                               "戲飛待繳", "門票未清",
                               "演唱會未清", "門票逾期",
                               "演唱會逾期",
                               "戲院退款待收",
                               "演唱會退款待收",
                               "門票退款待收",
                               "娛樂津貼待領",
                               "娛樂補貼待領",
                               "待收娛樂津貼",
                               "課金預算", "主題公園預算",
                               "累計演唱會開支",
                               "演唱會開支總額",
                               "累計課金開支", "課金總額",
                               "entertainment budget",
                               "free ticket",
                               "cumulative entertainment"]) {
            return true
        }
        return false
    }

    /// Round49：美容院會員登記／剪髮預約登記簡寫
    /// 入面嘅「登記／預約／參加」係開支名本身，唔
    /// 係推廣文案。只認呢啲字眼嘅美容簡寫，美容優
    /// 惠唔入呢度；推廣訊號少過兩組先豁免。
    private static func isBeautyShorthand(_ lower: String) -> Bool {
        beautyKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "預約", "會員登記",
                                   "剪髮登記"])
            && promoSignalCount(lower) < 2
    }

    /// Round49：美容預算／預計美容開支／累計美容
    /// 開支／免費 facial／美容積分／待收美容退款
    /// ／美容套票未付款係未俾未收或者快照，唔係今
    /// 次交易；以前「美容預算 HKD 2,000」「免費
    /// facial HKD 680」會當支出入帳，真俾錢嗰陣
    /// 再入一次雙重計算。已有明確完成字眼（已扣
    /// 賬／已付款…）嗰陣 caller 唔適用，明細同時
    /// 寫預算同實付剪髮照入實付嗰筆（金額計分預
    /// 算標籤扣分）。
    private static func isBeautyNotice(_ lower: String) -> Bool {
        guard beautyKind(in: lower) != nil
            || containsAny(lower, ["美容預算", "剪髮預算",
                                   "facial預算", "預計美容",
                                   "累計美容", "美容開支總額",
                                   "美容總額", "免費facial",
                                   "免費剪髮", "美容積分",
                                   "套票未付款", "未付款套票",
                                   "待收美容退款",
                                   "美容退款申請中",
                                   "美容津貼待領",
                                   "美容補貼待領",
                                   "待收美容津貼",
                                   // Round50 sweep：津貼待
                                   // 領／申請中 beautyKind
                                   // 排除薪金詞，guard 要
                                   // 自己認。
                                   "理髮津貼待領",
                                   "美容津貼申請中",
                                   "待收美容補貼",
                                   // CI355：facial／美容未清逾期
                                   // guard 要自己認。
                                   "facial未清", "facial逾期",
                                   "美容未清", "剪髮未清",
                                   "美容逾期", "剪髮逾期",
                                   "美甲未清", "美甲逾期",
                                   "脫毛未清", "脫毛逾期"])
        else { return false }
        if containsAny(lower, ["美容預算", "美容開支預算",
                               "剪髮預算", "facial預算",
                               "預計美容", "預計美容開支",
                               "預計剪髮開支",
                               "累計美容開支", "美容開支總額",
                               "累計剪髮開支", "美容總額",
                               "剪髮總額", "facial總額",
                               "免費facial", "免費剪髮",
                               "免費美容", "美容積分",
                               "積分價值", "套票未付款",
                               "未付款套票", "套票待付款",
                               "待收美容退款",
                               "待收剪髮退款",
                               "美容退款申請中",
                               "剪髮退款申請中",
                               "facial退款申請中",
                               "美容待繳", "剪髮待繳",
                               "facial待繳", "美容未清",
                               "剪髮未清", "美容逾期",
                               "剪髮逾期", "美容退款待收",
                               "剪髮退款待收",
                               "美容津貼待領",
                               "美容補貼待領",
                               "待收美容津貼",
                               "累計facial開支",
                               "facial開支總額",
                               // Round50 compile sweep
                               // 修 Round49：美甲脫毛待
                               // 繳未清逾期、facial 未清
                               // 逾期、退款待收、津貼待
                               // 領申請中、美甲脫毛預算
                               // 累計以前提早入帳。
                               "美甲待繳", "美甲未清",
                               "美甲逾期", "脫毛待繳",
                               "脫毛未清", "脫毛逾期",
                               "facial未清", "facial逾期",
                               "美容套票待繳", "套票待繳",
                               "facial退款待收",
                               "美甲退款待收",
                               "脫毛退款待收",
                               "理髮津貼待領",
                               "美容津貼申請中",
                               "待收美容補貼",
                               "美甲預算", "脫毛預算",
                               "累計美甲開支",
                               "累計脫毛開支",
                               "美甲總額", "脫毛總額",
                               "免費美甲", "免費脫毛",
                               "beauty budget",
                               "free facial",
                               "cumulative beauty"]) {
            return true
        }
        return false
    }

    /// Round50：診所登記／疫苗預約登記簡寫入面
    /// 嘅「登記／預約／申請」係開支名本身，唔係
    /// 推廣文案。只認呢啲字眼嘅醫療簡寫，醫療優
    /// 惠唔入呢度；推廣訊號少過兩組先豁免。
    private static func isMedicalShorthand(_ lower: String) -> Bool {
        medicalKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "預約", "會員登記",
                                   "診所登記", "疫苗登記"])
            && promoSignalCount(lower) < 2
    }

    /// Round50：醫療預算／預計醫療開支／累計醫
    /// 療開支／免費體檢／醫療積分／待收醫療退款
    /// ／診金未付款係未俾未收或者快照，唔係今次
    /// 交易；以前「醫療預算 HKD 5,000」「免費體
    /// 檢 HKD 1,200」會當支出入帳，真俾錢嗰陣再
    /// 入一次雙重計算。已有明確完成字眼（已扣賬
    /// ／已付款…）嗰陣 caller 唔適用，明細同時
    /// 寫預算同實付診金照入實付嗰筆（金額計分預
    /// 算標籤扣分）。
    private static func isMedicalNotice(_ lower: String) -> Bool {
        guard medicalKind(in: lower) != nil
            || containsAny(lower, ["醫療預算", "診金預算",
                                   "藥費預算", "預計醫療",
                                   "累計醫療", "醫療開支總額",
                                   "醫療總額", "免費體檢",
                                   "免費驗身", "醫療積分",
                                   "診金未付款", "未付款診金",
                                   "待收醫療退款",
                                   "醫療退款申請中",
                                   "醫療津貼待領",
                                   "醫療補貼待領",
                                   "待收醫療津貼",
                                   // Round51 sweep：津貼
                                   // 申請中／待收補貼
                                   // medicalKind 排除薪
                                   // 金詞，guard 要自己
                                   // 認。
                                   "醫療津貼申請中",
                                   "醫療補貼申請中",
                                   "待收醫療補貼"])
        else { return false }
        if containsAny(lower, ["醫療預算", "醫療開支預算",
                               "診金預算", "藥費預算",
                               "預計醫療", "預計醫療開支",
                               "預計診金開支",
                               "累計醫療開支", "醫療開支總額",
                               "累計診金開支", "醫療總額",
                               "診金總額", "藥費總額",
                               "免費體檢", "免費驗身",
                               "免費醫療", "醫療積分",
                               "積分價值", "診金未付款",
                               "未付款診金", "診金待付款",
                               "待收醫療退款",
                               "待收診金退款",
                               "醫療退款申請中",
                               "診金退款申請中",
                               "藥費退款申請中",
                               "醫療待繳", "診金待繳",
                               "藥費待繳", "醫療未清",
                               "診金未清", "醫療逾期",
                               "診金逾期", "醫療退款待收",
                               "診金退款待收",
                               "醫療津貼待領",
                               "醫療補貼待領",
                               "待收醫療津貼",
                               "累計藥費開支",
                               "藥費開支總額",
                               // Round51 compile sweep
                               // 修 Round50：牙醫住院
                               // 藥費體檢中醫門診待繳
                               // 未清逾期、退款待收、
                               // 津貼申請中、牙醫體檢
                               // 預算累計以前提早入帳。
                               "牙醫待繳", "牙醫未清",
                               "牙醫逾期", "補牙待繳",
                               "住院待繳", "住院未清",
                               "住院逾期", "手術待繳",
                               "藥費未清", "藥費逾期",
                               "體檢待繳", "體檢未清",
                               "中醫待繳", "推拿待繳",
                               "疫苗待繳", "門診待繳",
                               "門診未清", "覆診待繳",
                               "醫院待繳", "診所待繳",
                               "藥房待繳",
                               "藥費退款待收",
                               "牙醫退款待收",
                               "牙科退款待收",
                               "住院退款待收",
                               "體檢退款待收",
                               "中醫退款待收",
                               "待收藥費退款",
                               "待收牙醫退款",
                               "待收住院退款",
                               "醫療津貼申請中",
                               "醫療補貼申請中",
                               "待收醫療補貼",
                               "牙醫預算", "體檢預算",
                               "住院預算",
                               "累計牙醫開支",
                               "累計體檢開支",
                               "牙醫總額", "體檢總額",
                               "免費疫苗", "免費診症",
                               "免費洗牙",
                               "medical budget",
                               "free health check",
                               "cumulative medical"]) {
            return true
        }
        return false
    }


    /// Round51：寵物會員登記／寵物展登記／獸醫預
    /// 約登記簡寫入面嘅「登記／預約／參加」係開支
    /// 名本身，唔係推廣文案。只認呢啲字眼嘅寵物簡
    /// 寫，寵物優惠唔入呢度；推廣訊號少過兩組先豁
    /// 免。
    private static func isPetShorthand(_ lower: String) -> Bool {
        petKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "預約", "會員登記",
                                   "寵物登記", "狗牌登記"])
            && promoSignalCount(lower) < 2
    }

    /// Round51：寵物預算／預計寵物開支／累計寵物
    /// 開支／免費寵物美容／寵物積分／待收寵物退款
    /// ／貓糧未付款係未俾未收或者快照，唔係今次交
    /// 易；以前「寵物預算 HKD 2,000」「免費寵物美
    /// 容 HKD 380」會當支出入帳，真俾錢嗰陣再入
    /// 一次雙重計算。已有明確完成字眼（已扣賬／已
    /// 付款…）嗰陣 caller 唔適用，明細同時寫預算
    /// 同實付貓糧照入實付嗰筆（金額計分預算標籤扣
    /// 分）。
    private static func isPetNotice(_ lower: String) -> Bool {
        guard petKind(in: lower) != nil
            || containsAny(lower, ["寵物預算", "貓糧預算",
                                   "獸醫預算", "預計寵物",
                                   "累計寵物", "寵物開支總額",
                                   "寵物總額", "免費寵物美容",
                                   "免費獸醫", "寵物積分",
                                   "貓糧未付款", "未付款貓糧",
                                   "待收寵物退款",
                                   "寵物退款申請中",
                                   "寵物津貼待領",
                                   "寵物補貼待領",
                                   "待收寵物津貼",
                                   "寵物補貼申請中",
                                   "待收寵物補貼",
                                   // Round52 sweep 補：津
                                   // 貼申請中 petKind 排
                                   // 除薪金詞，guard 要
                                   // 自己認。
                                   "寵物津貼申請中"])
        else { return false }
        if containsAny(lower, ["寵物預算", "寵物開支預算",
                               "貓糧預算", "獸醫預算",
                               "預計寵物", "預計寵物開支",
                               "預計貓糧開支",
                               "累計寵物開支", "寵物開支總額",
                               "累計貓糧開支", "寵物總額",
                               "貓糧總額", "獸醫總額",
                               "免費寵物美容", "免費獸醫",
                               "免費寵物", "寵物積分",
                               "積分價值", "貓糧未付款",
                               "未付款貓糧", "貓糧待付款",
                               "待收寵物退款",
                               "待收貓糧退款",
                               "寵物退款申請中",
                               "貓糧退款申請中",
                               "獸醫退款申請中",
                               "寵物待繳", "貓糧待繳",
                               "獸醫待繳", "寵物未清",
                               "貓糧未清", "寵物逾期",
                               "貓糧逾期", "寵物退款待收",
                               "貓糧退款待收",
                               "寵物津貼待領",
                               "寵物補貼待領",
                               "待收寵物津貼",
                               "累計獸醫開支",
                               "獸醫開支總額",
                               "寵物補貼申請中",
                               "待收寵物補貼",
                               "寵物美容待繳",
                               "寵物寄宿待繳",
                               "寵物美容未清",
                               "寵物寄宿未清",
                               // Round52 sweep：毛孩／絕育
                               // ／貓糧待繳未清逾期、毛孩預
                               // 算累計以前提早入帳。
                               "毛孩待繳", "毛孩未清",
                               "毛孩逾期", "絕育待繳",
                               "絕育未清", "貓糧未清",
                               "毛孩預算", "累計毛孩開支",
                               "毛孩開支總額", "毛孩總額",
                               "寵物退款待收", "絕育預算",
                               // Round52 sweep 補：狗
                               // 糧獸醫待繳未清逾期、
                               // 退款待收、津貼申請
                               // 中、預算累計、未付款
                               // 以前提早入帳。
                               "狗糧待繳", "狗糧未清",
                               "獸醫未清", "獸醫逾期",
                               "寵物美容逾期",
                               "寵物寄宿逾期",
                               "獸醫退款待收",
                               "狗糧退款待收",
                               "寵物美容退款待收",
                               "待收獸醫退款",
                               "待收狗糧退款",
                               "寵物津貼申請中",
                               "狗糧預算", "寵物美容預算",
                               "累計狗糧開支",
                               "寵物未付款", "獸醫未付款",
                               "狗糧未付款", "未付款寵物",
                               "未付款獸醫",
                               "pet budget",
                               "free pet grooming",
                               "cumulative pet"]) {
            return true
        }
        return false
    }

    /// Round52：聚會登記／派對報名參加簡寫入面
    /// 嘅「登記／報名／參加」係開支名本身，唔係
    /// 推廣文案。只認呢啲字眼嘅社交簡寫，派對優
    /// 惠唔入呢度；推廣訊號少過兩組先豁免。
    private static func isSocialShorthand(_ lower: String) -> Bool {
        socialKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "預約", "會員登記",
                                   "聚會登記", "派對報名"])
            && promoSignalCount(lower) < 2
    }

    /// Round52：社交預算／預計社交開支／累計社交
    /// 開支／免費派對／待收利是／聚餐未付款係未
    /// 俾未收或者快照，唔係今次交易；以前「社交
    /// 預算 HKD 5,000」「免費派對 HKD 680」會當
    /// 支出入帳，真俾錢嗰陣再入一次雙重計算。已
    /// 有明確完成字眼（已扣賬／已付款…）嗰陣
    /// caller 唔適用，明細同時寫預算同實付利是照
    /// 入實付嗰筆（金額計分預算標籤扣分）。
    private static func isSocialNotice(_ lower: String) -> Bool {
        guard socialKind(in: lower) != nil
            || containsAny(lower, ["社交預算", "利是預算",
                                   "聚會預算", "預計社交",
                                   "累計社交", "社交開支總額",
                                   "社交總額", "免費派對",
                                   "聚餐未付款", "未付款聚餐",
                                   "待收利是", "利是待領",
                                   "聚會退款申請中",
                                   "社交津貼待領",
                                   "社交補貼待領",
                                   "待收社交津貼",
                                   "社交補貼申請中",
                                   "待收社交補貼",
                                   // Round53 sweep：開工
                                   // 利是待領／社交津貼
                                   // 申請中 socialKind 排
                                   // 除（薪金），guard 要
                                   // 明列先入到通知判斷。
                                   "社交津貼申請中",
                                   "開工利是待領",
                                   "開工利是申請中",
                                   "待收開工利是"])
        else { return false }
        if containsAny(lower, ["社交預算", "社交開支預算",
                               "利是預算", "聚會預算",
                               "派對預算", "預計社交",
                               "預計社交開支", "預計利是開支",
                               "累計社交開支", "社交開支總額",
                               "累計利是開支", "社交總額",
                               "利是總額", "聚會總額",
                               "免費派對", "免費聚會",
                               "免費社交", "社交積分",
                               "積分價值", "聚餐未付款",
                               "未付款聚餐", "聚餐待付款",
                               "待收利是", "待收紅包",
                               "利是待領", "紅包待領",
                               "聚會退款申請中",
                               "派對退款申請中",
                               "社交待繳", "聚餐待繳",
                               "派對待繳", "社交未清",
                               "聚餐未清", "社交逾期",
                               "聚餐逾期", "社交退款待收",
                               "聚會退款待收",
                               "社交津貼待領",
                               "社交補貼待領",
                               "待收社交津貼",
                               "累計聚會開支",
                               "聚會開支總額",
                               "社交補貼申請中",
                               "待收社交補貼",
                               "派對待繳", "派對未清",
                               // Round53 sweep：利是聚
                               // 會送禮待繳未清逾期／
                               // 預算累計／退款待收以
                               // 前提早入帳雙重計算。
                               "利是待繳", "利是未清",
                               "利是逾期", "聚會待繳",
                               "聚會未清", "聚會逾期",
                               "派對逾期", "送禮待繳",
                               "送禮預算", "生日禮物預算",
                               "團年飯預算", "團年飯待繳",
                               "夾錢待繳", "夾錢未清",
                               "聚餐預算", "累計派對開支",
                               "累計送禮開支",
                               "派對退款待收",
                               "利是退款待收",
                               "社交津貼申請中",
                               "開工利是待領",
                               "開工利是申請中",
                               "待收開工利是",
                               "social budget",
                               "free party",
                               "cumulative social"]) {
            return true
        }
        return false
    }

    /// Round53：課程登記／培訓報名／講座參加／留
    /// 學申請簡寫入面嘅「登記／報名／參加／申請」
    /// 係開支名本身，唔係推廣文案。只認呢啲字眼嘅
    /// 教育簡寫，課程優惠唔入呢度；推廣訊號少過兩
    /// 組先豁免。
    private static func isEducationShorthand(_ lower: String) -> Bool {
        educationKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "預約", "會員登記",
                                   "課程登記", "培訓報名",
                                   "講座報名", "留學申請"])
            && promoSignalCount(lower) < 2
    }

    /// Round53：教育預算／預計教育開支／累計教育
    /// 開支／免費課程／課程未付款／教育津貼待領係
    /// 未俾未收或者快照，唔係今次交易；以前「教育
    /// 預算 HKD 5,000」「免費課程 HKD 680」會當
    /// 支出入帳，真俾錢嗰陣再入一次雙重計算。已有
    /// 明確完成字眼（已扣賬／已付款…）嗰陣 caller
    /// 唔適用，明細同時寫預算同實付課程費照入實付
    /// 嗰筆（金額計分預算標籤扣分）。
    private static func isEducationNotice(_ lower: String) -> Bool {
        guard educationKind(in: lower) != nil
            || containsAny(lower, ["教育預算", "培訓預算",
                                   "進修預算", "課程預算",
                                   "預計教育", "累計教育",
                                   "教育開支總額", "教育總額",
                                   "免費課程", "免費講座",
                                   "免費培訓", "免費網課",
                                   "教育積分",
                                   "課程未付款",
                                   "未付款課程", "網課未付款",
                                   "課程待付款",
                                   "待收教育津貼",
                                   "教育津貼待領",
                                   "培訓津貼待領",
                                   "進修津貼待領",
                                   "課程退款申請中",
                                   "培訓退款申請中",
                                   "教育待繳", "課程待繳",
                                   "培訓待繳", "教育未清",
                                   "課程未清", "教育逾期",
                                   "課程逾期",
                                   "教育退款待收",
                                   "課程退款待收",
                                   // Round54 sweep：網課
                                   // 待繳／教材預算／津貼
                                   // 申請中 educationKind
                                   // 排除（薪金）或者冇教
                                   // 育複合詞，guard 要明
                                   // 列先入到通知判斷。
                                   "網課預算",
                                   "教材預算", "講座預算",
                                   "累計網課", "累計教材",
                                   "網課待繳", "教材待繳",
                                   "講座待繳", "培訓未清",
                                   "教育津貼申請中",
                                   "培訓津貼申請中",
                                   "待收培訓津貼",
                                   "教育補貼待領",
                                   "進修津貼待領"])
        else { return false }
        if containsAny(lower, ["教育預算", "教育開支預算",
                               "培訓預算", "進修預算",
                               "課程預算", "預計教育",
                               "預計教育開支", "預計培訓開支",
                               "累計教育開支", "教育開支總額",
                               "累計培訓開支", "教育總額",
                               "培訓總額", "課程總額",
                               "免費課程", "免費講座",
                               "免費培訓", "免費網課",
                               "教育積分", "積分價值",
                               "課程未付款", "未付款課程",
                               "網課未付款", "課程待付款",
                               "待收教育津貼", "教育津貼待領",
                               "培訓津貼待領", "進修津貼待領",
                               "課程退款申請中",
                               "培訓退款申請中",
                               "教育待繳", "課程待繳",
                               "培訓待繳", "教育未清",
                               "課程未清", "教育逾期",
                               "課程逾期", "教育退款待收",
                               "課程退款待收",
                               "education budget",
                               "free course",
                               "cumulative education",
                               // Round54 sweep：網課教
                               // 材講座待繳未清逾期／
                               // 預算累計／津貼申請中
                               // 以前提早入帳雙重計算。
                               "網課待繳", "網課未清",
                               "網課逾期", "教材待繳",
                               "教材未清", "講座待繳",
                               "培訓未清", "培訓逾期",
                               "網課預算", "教材預算",
                               "講座預算", "累計網課開支",
                               "累計教材開支", "網課總額",
                               "教材總額", "網課退款待收",
                               "教材退款待收",
                               "教育津貼申請中",
                               "培訓津貼申請中",
                               "待收培訓津貼",
                               "教育補貼待領",
                               "進修津貼待領"]) {
            return true
        }
        return false
    }

    /// Round54：旅行團報名／酒店預訂／機票預訂簡
    /// 寫入面嘅「報名／預訂／登記／申請」係開支名
    /// 本身，唔係推廣文案。只認呢啲字眼嘅旅行簡
    /// 寫，旅行優惠唔入呢度；推廣訊號少過兩組先
    /// 豁免。
    private static func isTravelShorthand(_ lower: String) -> Bool {
        travelKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "預約", "預訂",
                                   "旅行登記", "旅行團報名",
                                   "旅遊報名", "酒店預訂",
                                   "機票預訂"])
            && promoSignalCount(lower) < 2
    }

    /// Round54：旅行預算／預計旅行開支／累計旅行
    /// 開支／免費旅行／酒店未付款／旅遊津貼待領係
    /// 未俾未收或者快照，唔係今次交易；以前「旅
    /// 行預算 HKD 20,000」「免費旅行 HKD
    /// 3,800」會當支出入帳，真俾錢嗰陣再入一次
    /// 雙重計算。已有明確完成字眼（已扣賬／已付
    /// 款…）嗰陣 caller 唔適用，明細同時寫預算
    /// 同實付機票照入實付嗰筆（金額計分預算標籤
    /// 扣分）。
    private static func isTravelNotice(_ lower: String) -> Bool {
        guard travelKind(in: lower) != nil
            || containsAny(lower, ["旅行預算", "旅遊預算",
                                   "機票預算", "酒店預算",
                                   "預計旅行", "累計旅行",
                                   "旅行開支總額", "旅行總額",
                                   "免費旅行", "免費機票",
                                   "免費酒店", "旅行積分",
                                   "酒店未付款",
                                   "未付款酒店", "機票未付款",
                                   "待收旅遊津貼",
                                   "旅遊津貼待領",
                                   "出差津貼待領",
                                   "機票退款申請中",
                                   "旅行待繳", "酒店待繳",
                                   "旅行未清", "酒店逾期",
                                   // Round55 sweep：旅行
                                   // 團住宿訂房郵輪待繳預
                                   // 算／津貼申請中
                                   // travelKind 排除（薪
                                   // 金）或者冇旅行複合
                                   // 詞，guard 要明列。
                                   "旅行團預算", "住宿預算",
                                   "訂房預算", "郵輪預算",
                                   "累計酒店開支",
                                   "累計機票開支",
                                   "累計旅行團開支",
                                   "酒店總額", "旅行團總額",
                                   "旅遊津貼申請中",
                                   "旅行津貼申請中",
                                   "出差津貼申請中",
                                   "待收出差津貼",
                                   "旅遊補貼待領",
                                   "旅行補貼待領",
                                   "出差補貼待領",
                                   "旅行團退款申請中",
                                   "住宿退款待收"])
        else { return false }
        if containsAny(lower, ["旅行預算", "旅行開支預算",
                               "旅遊預算", "機票預算",
                               "酒店預算", "預計旅行",
                               "預計旅行開支", "預計旅遊開支",
                               "累計旅行開支", "旅行開支總額",
                               "累計旅遊開支", "旅行總額",
                               "旅遊總額", "機票總額",
                               "免費旅行", "免費機票",
                               "免費酒店", "免費旅行團",
                               "旅行積分", "積分價值",
                               "酒店未付款", "未付款酒店",
                               "機票未付款", "酒店待付款",
                               "待收旅遊津貼", "旅遊津貼待領",
                               "出差津貼待領", "旅行津貼待領",
                               "機票退款申請中",
                               "酒店退款申請中",
                               "旅行待繳", "酒店待繳",
                               "機票待繳", "旅行未清",
                               "酒店未清", "旅行逾期",
                               "酒店逾期", "旅行退款待收",
                               "機票退款待收", "酒店退款待收",
                               "travel budget",
                               "free trip",
                               "cumulative travel",
                               // Round55 sweep：旅行團
                               // 住宿訂房民宿郵輪景點
                               // 待繳未清逾期／預算累
                               // 計總額／津貼申請中以
                               // 前提早入帳雙重計算。
                               "旅行團待繳", "旅行團未清",
                               "旅行團逾期", "住宿待繳",
                               "住宿未清", "訂房待繳",
                               "訂房未清", "民宿待繳",
                               "郵輪待繳", "郵輪未清",
                               "景點門票待繳", "導遊費待繳",
                               "自由行待繳", "旅行團預算",
                               "住宿預算", "訂房預算",
                               "民宿預算", "郵輪預算",
                               "自由行預算", "機加酒預算",
                               "累計酒店開支", "累計機票開支",
                               "累計旅行團開支", "酒店總額",
                               "旅行團總額", "住宿總額",
                               "免費住宿", "免費郵輪",
                               "旅遊津貼申請中",
                               "旅行津貼申請中",
                               "出差津貼申請中",
                               "待收出差津貼",
                               "旅遊補貼待領", "旅行補貼待領",
                               "出差補貼待領",
                               "旅遊補貼申請中",
                               "旅行團退款申請中",
                               "旅行團退款待收",
                               "住宿退款待收", "住宿退款申請中",
                               "訂房退款待收", "郵輪退款待收"]) {
            return true
        }
        return false
    }

    /// Round55：訂閱登記／會員登記／訂閱申請簡寫
    /// 入面嘅「登記／申請」係開支名本身，唔係推
    /// 廣文案。只認呢啲字眼嘅訂閱簡寫，訂閱優惠
    /// 唔入呢度；推廣訊號少過兩組先豁免。
    private static func isSubscriptionShorthand(_ lower: String) -> Bool {
        subscriptionKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "預約",
                                   "訂閱登記", "訂閱申請",
                                   "會員登記"])
            && promoSignalCount(lower) < 2
    }

    /// Round55：訂閱預算／預計訂閱開支／累計訂閱
    /// 開支／免費試用／即將續訂／訂閱到期／訂閱
    /// 未付款／訂閱津貼待領係未俾未收或者快照，
    /// 唔係今次交易；以前「訂閱預算 HKD 500」
    /// 「免費試用訂閱 HKD 88」「Netflix 即將續
    /// 訂 HKD 98」會當支出入帳，真扣賬嗰陣再入
    /// 一次雙重計算。已有明確完成字眼（已扣賬／
    /// 已付款…）嗰陣 caller 唔適用，明細同時寫
    /// 預算同實付訂閱費照入實付嗰筆（金額計分預
    /// 算標籤扣分）。取消訂閱冇退款字眼係停用通
    /// 知唔入帳；取消訂閱退款係收入照入。
    private static func isSubscriptionNotice(_ lower: String) -> Bool {
        guard subscriptionKind(in: lower) != nil
            || containsAny(lower, ["訂閱預算", "串流預算",
                                   "預計訂閱", "累計訂閱",
                                   "訂閱開支總額", "訂閱總額",
                                   "免費試用", "免費訂閱",
                                   "試用期", "即將續訂",
                                   "續訂提醒", "訂閱到期",
                                   "訂閱未付款", "未付款訂閱",
                                   "待收訂閱津貼",
                                   "訂閱津貼待領",
                                   "訂閱退款申請中",
                                   "訂閱待繳", "訂閱未清",
                                   "訂閱逾期", "取消訂閱"])
        else { return false }
        if lower.contains("取消訂閱"),
           !containsAny(lower, ["退款", "退回", "回贈",
                                "已入賬", "已入帳"]) {
            return true
        }
        if containsAny(lower, ["訂閱預算", "訂閱開支預算",
                               "串流預算", "預計訂閱",
                               "預計訂閱開支", "累計訂閱開支",
                               "訂閱開支總額", "訂閱總額",
                               "免費試用", "免費訂閱",
                               "試用期訂閱", "訂閱試用",
                               "即將續訂", "續訂提醒",
                               "訂閱即將到期", "訂閱到期",
                               "訂閱未付款", "未付款訂閱",
                               "netflix未付款",
                               "訂閱待付款", "待收訂閱津貼",
                               "訂閱津貼待領", "訂閱補貼待領",
                               "訂閱津貼申請中",
                               "訂閱退款申請中",
                               "訂閱待繳", "訂閱未清",
                               "訂閱逾期", "訂閱退款待收",
                               "待收訂閱退款",
                               "subscription budget",
                               "free trial", "trial period",
                               "will renew", "renewal reminder",
                               "cumulative subscription"]) {
            return true
        }
        return false
    }

    /// Round56：租屋登記／租金登記簡寫入面嘅「登
    /// 記」係開支名本身，唔係推廣文案。只認呢啲字
    /// 眼嘅租金簡寫，租屋優惠唔入呢度；推廣訊號少
    /// 過兩組先豁免。
    private static func isRentShorthand(_ lower: String) -> Bool {
        rentKind(in: lower) != nil
            && containsAny(lower, ["申請", "登記", "參加",
                                   "報名", "預約",
                                   "租屋登記", "租金登記"])
            && promoSignalCount(lower) < 2
    }

    /// Round56：租金預算／預計租金／累計租金開支／
    /// 租金待繳未付欠租／加租續租通知／租約到期／
    /// 免租期／租金津貼待領係未俾未收或者快照，唔
    /// 係今次交易；以前「租金預算 HKD 15,000」「租
    /// 金未付 HKD 15,000」「加租通知 HKD 1,000」
    /// 會當支出入帳，真交租嗰陣再入一次雙重計算。
    /// 已有明確完成字眼（已扣賬／已付款…）嗰陣
    /// caller 唔適用，明細同時寫預算同實付租金照入
    /// 實付嗰筆（金額計分預算標籤扣分）。
    private static func isRentNotice(_ lower: String) -> Bool {
        guard rentKind(in: lower) != nil
            || containsAny(lower, ["租金預算", "租屋預算",
                                   "房租預算", "預計租金",
                                   "預計交租", "累計租金",
                                   "租金開支總額", "租金總額",
                                   "交租總額", "租金待繳",
                                   "租金未付", "未付租金",
                                   "租金未清", "租金逾期",
                                   "欠租", "拖欠租金",
                                   "交租提醒", "租金到期",
                                   "租約到期", "續租通知",
                                   "加租通知", "免租期",
                                   "租金津貼待領",
                                   "租金補貼待領",
                                   "待收租金津貼",
                                   "租金退款申請中",
                                   "租金退款待收",
                                   "待收租金退款",
                                   "租金待付款"])
        else { return false }
        if containsAny(lower, ["租金預算", "租屋預算",
                               "房租預算", "預計租金",
                               "預計交租", "累計租金開支",
                               "累計交租", "租金開支總額",
                               "租金總額", "交租總額",
                               "租金待繳", "租金未付",
                               "未付租金", "租金未清",
                               "租金逾期", "欠租",
                               "拖欠租金", "交租提醒",
                               "租金到期", "租約到期",
                               "續租通知", "加租通知",
                               "免租期", "租金津貼待領",
                               "租金補貼待領",
                               "待收租金津貼",
                               "租金退款申請中",
                               "租金退款待收",
                               "待收租金退款",
                               "租金待付款",
                               "rent budget", "rent due",
                               "cumulative rent"]) {
            return true
        }
        return false
    }

    /// Round57：薪金預算／預計薪金／累計薪金／薪
    /// 金待領未出糧欠薪／加薪減薪花紅通知／出糧日
    /// 係未收或者快照，唔係今次交易；以前「薪金預
    /// 算 HKD 30,000」「未出糧 HKD 30,000」「加薪
    /// 通知 HKD 2,000」會當收入入帳，真出糧嗰陣再
    /// 入一次雙重計算。已有明確完成字眼（已入賬／
    /// 已存入…）嗰陣 caller 唔適用，明細同時寫預算
    /// 同實收薪金照入實收嗰筆（金額計分預算標籤扣
    /// 分）。
    private static func isSalaryNotice(_ lower: String) -> Bool {
        // Round58 sweep 修 Round57：薪金／工資／出糧
        // 通知同花紅通知一樣係未收款通知（已有明確完
        // 成字眼嗰陣 caller 豁免，真入賬通知照入帳）；
        // 以前裸「薪金通知 HKD 30,000」會提早當收入。
        let noticeKeywords = ["薪金預算", "工資預算",
                              "花紅預算", "預計薪金",
                              "預計工資", "預計花紅",
                              "累計薪金", "累計工資",
                              "薪金總額", "工資總額",
                              "花紅總額", "薪金待領",
                              "待收薪金", "花紅待領",
                              "待收花紅", "未出糧",
                              "欠薪", "拖欠薪金",
                              "加薪通知", "減薪通知",
                              "花紅通知", "出糧日",
                              "薪金通知", "工資通知",
                              "月薪通知", "雙糧通知",
                              "獎金通知", "津貼通知",
                              "職津通知", "日薪通知",
                              "出糧通知", "人工成本通知",
                              "薪金申請中", "工資申請中",
                              "salary budget",
                              "cumulative salary"]
        guard salaryKind(in: lower) != nil
            || containsAny(lower, noticeKeywords)
        else { return false }
        return containsAny(lower, noticeKeywords)
    }

    /// Round58：信用額度提升調整／截數日／到期還
    /// 款日／最低還款／積分結餘到期／年費豁免係通
    /// 知快照，錢未郁，唔入帳；以前「信用額度已提
    /// 升至 HKD 100,000」會當收入／轉賬爆數、「到
    /// 期還款日 HKD 5,000」會提早當還款轉賬，真還
    /// 款嗰陣再入一次。已有明確完成字眼（已扣賬／
    /// 還款成功／簽帳成功…）嗰陣 caller 唔適用，明
    /// 細同時寫還款成功同最低還款額照入還款嗰筆。
    private static func isCreditCardNotice(_ lower: String) -> Bool {
        // Round59 sweep 修 Round58：還款／自動還款／
        // 年費／回贈／預借現金通知同到期還款通知一
        // 樣係錢未郁嘅通知（跟薪金通知修法一致），
        // 以前裸「信用卡還款通知／年費通知／現金回
        // 贈通知 HKD …」會提早入帳，真交易嗰陣再入
        // 一次；已有明確完成字眼嗰陣 caller 豁免，
        // 真入賬通知照入帳。
        // GH325：「可用信用額 HKD 20,000，閣下於百佳
        // 簽賬 HKD 342.50」係真簽賬順帶提可用額，唔係
        // 純額度通知——有簽賬／碌卡字眼、又冇截數／
        // 到期還款／最低還款／積分等通知字眼嗰陣唔算
        // 通知，照入支出（金額計分會揀簽賬額，唔揀
        // 可用信用額）。純「可用信用額 HKD 80,000」
        // 冇簽賬字眼，照舊忽略。
        if containsAny(lower, ["簽賬", "簽帳", "碌卡",
                               "刷卡", "charged", "purchase"]),
           !containsAny(lower, ["截數日", "結單日",
                                "到期還款", "還款到期",
                                "還款通知", "年費通知",
                                "回贈通知", "預借現金通知",
                                "最低還款", "minimum payment",
                                "積分結餘", "可用積分",
                                "積分到期", "年費豁免",
                                "payment due date",
                                "statement date",
                                "annual fee waived"]) {
            return false
        }
        return containsAny(lower, ["信用額度", "可用信用額",
                            "credit limit", "截數日",
                            "結單日", "到期還款日",
                            "還款到期日", "還款日通知",
                            "到期還款通知", "還款到期通知",
                            "信用卡還款通知", "自動還款通知",
                            "還款通知", "年費通知",
                            "現金回贈通知", "回贈通知",
                            "預借現金通知",
                            "payment due date",
                            "statement date", "最低還款",
                            "minimum payment", "積分結餘",
                            "可用積分", "積分到期",
                            "年費豁免", "annual fee waived",
                            // Overnight round4 A9：利息／手續費
                            // 等豁免同年費豁免一樣錢冇郁，以前
                            // 當支出入帳。唔入上面 GH325 排除表：
                            // 真簽賬順帶提豁免照入簽賬嗰筆。
                            "利息豁免", "手續費豁免", "遲還費豁免",
                            "財務費豁免", "已獲豁免", "獲豁免",
                            "interest waived", "fee waived",
                            "charges waived"])
    }

    /// Round58：現金回贈／簽帳簡寫入面嘅「回贈」
    /// 係交易名本身，唔係推廣文案；推廣訊號少過兩
    /// 組先豁免，回贈高達立即申請（多組訊號）照忽
    /// 略。
    private static func isCreditCardShorthand(_ lower: String) -> Bool {
        creditCardKind(in: lower) != nil && promoSignalCount(lower) < 2
    }

    /// Overnight 2026-12-15 Part A A2：已完成消費＋推廣尾巴。
    /// 「閣下於百佳簽賬 HKD 100.00，享5%現金回贈，條款及
    /// 細則適用」係真簽賬順帶提回贈同條款 footer，唔係推廣；
    /// 以前回贈＋條款兩組推廣訊號就成條忽略。認「於／在／喺
    /// <商戶> 簽賬／簽帳／消費／碌卡／刷卡 <貨幣金額>」呢個
    /// 過去式句式先豁免推廣守衛（金額照由 amountCandidates
    /// 抽，方向／分類照舊行）。門檻推廣（簽賬滿／消費滿）、
    /// 命令式推廣（立即登記／參加／申請／迎新／高達／數量
    /// 有限…）同「指定商戶」唔豁免，照舊當推廣忽略——
    /// 「於麥當勞簽賬滿 HKD180 回贈 HKD30，須登記參加」
    /// 唔會俾呢度放行。
    private static func isCompletedSpendWithPromoTail(
        _ lower: String
    ) -> Bool {
        if containsAny(lower, [
            "簽賬滿", "簽帳滿", "消費滿", "滿額", "指定商戶",
            "立即", "登記", "參加", "申請", "迎新", "高達",
            "只需", "低至", "數量有限", "送完即止", "售完即止",
            "親臨", "選購", "抽獎", "借定唔借", "還得到先好借",
            "推廣", "廣告", "promotion", "register", "join now"
        ]) {
            return false
        }
        // Overnight round30：銀行／八達通寫法一樣係已完成
        // 消費＋推廣尾巴——「HSBC信用卡簽賬 HKD 1,288，
        // 商戶：Apple Store，已獲回贈…條款及細則適用」
        // 「八達通扣款 HK$0.50（轉乘優惠後）」以前成條當
        // 推廣忽略。簽賬／扣款貼住貨幣金額、又有商戶標籤
        // 或者已獲／優惠後字眼先豁免；門檻／登記等推廣
        // 句式上面已經擋走。
        let labelledPattern = #"(?:簽賬|簽帳|扣款|消費)\s*(?:hkd|hk\$|usd|us\$|cny|rmb|jpy|krw|thb|eur|gbp|twd|sgd|aud|mop|\$|港幣|港元|人民幣|日圓|韓元|泰銖)\s*[-−]?\s*(?:[0-9][0-9,]*(?:\.[0-9]{1,2})?|\.[0-9]{1,2})"#
        if containsAny(lower, ["商戶：", "商戶:", "已獲",
                               "已享", "優惠後", "已賺取"]),
           let regex = try? NSRegularExpression(
               pattern: labelledPattern,
               options: [.caseInsensitive]),
           regex.firstMatch(
               in: lower,
               range: NSRange(location: 0,
                              length: (lower as NSString).length))
               != nil {
            return true
        }
        // 商戶名容許空格（Hutchison Telecom 呢啲英文多詞名），
        // 但唔可以跨標點子句。
        let pattern = #"(?<![請須將應定])(?:於|在|喺)\s*([^\n,，。;；:：]{1,30}?)\s*(?:簽賬|簽帳|消費|碌卡|刷卡)\s*(?:hkd|hk\$|usd|us\$|cny|rmb|jpy|krw|thb|eur|gbp|twd|sgd|aud|mop|\$|港幣|港元|人民幣|日圓|韓元|泰銖)\s*[-−]?\s*(?:[0-9][0-9,]*(?:\.[0-9]{1,2})?|\.[0-9]{1,2})"#
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.caseInsensitive]),
            let match = regex.firstMatch(
                in: lower,
                range: NSRange(location: 0,
                               length: (lower as NSString).length)),
            match.numberOfRanges > 1 else { return false }
        let merchant = (lower as NSString)
            .substring(with: match.range(at: 1))
            .trimmingCharacters(in: .whitespaces)
        // 商戶位唔可以係泛稱／卡種字眼，唔係「於信用卡簽賬」
        // 呢啲冇真商戶嘅推廣句式都會放行。
        return merchant.count >= 2
            && !containsAny(merchant, [
                "信用卡", "指定", "商戶", "門市", "本行", "銀行"
            ])
    }

    /// Round59：結餘通知／低結餘通知／自動轉帳失敗
    /// ／收費預告係通知快照，錢未郁，唔入帳；以前
    /// 「結餘通知 HKD 25,000」會當收入／轉賬、「自
    /// 動轉帳失敗」有機會當支出。已有明確完成字眼
    /// 嗰陣 caller 唔適用，明細同時寫已扣賬同結餘
    /// 照入收費嗰筆。
    private static func isBankFeesNotice(_ lower: String) -> Bool {
        containsAny(lower, ["結餘通知", "低結餘通知",
                            "結餘不足通知", "戶口結餘通知",
                            "balance notification",
                            "low balance alert",
                            "自動轉賬失敗", "自動轉帳失敗",
                            "自動轉賬未能", "自動轉帳未能",
                            "autopay failed",
                            "收費通知", "將會收取", "將於下月收取",
                            "fee notice", "fee will be charged"])
    }

    /// Round59：銀行回贈／開戶獎賞簡寫入面嘅「回
    /// 贈／獎賞」係交易名本身，唔係推廣文案；推廣
    /// 訊號少過兩組先豁免，獎賞高達立即申請照忽略。
    private static func isBankFeesShorthand(_ lower: String) -> Bool {
        bankFeesKind(in: lower) != nil && promoSignalCount(lower) < 2
    }

    /// Round60：錢包結餘／消費券到期餘額通知係快照，
    /// 錢未郁，唔入帳；已有明確完成字眼嗰陣 caller 豁免。
    private static func isEWalletNotice(_ lower: String) -> Bool {
        containsAny(lower, ["錢包結餘通知", "電子錢包結餘",
                            "錢包餘額通知", "消費券到期通知",
                            "消費券餘額", "消費券結餘",
                            "wallet balance notification",
                            "voucher balance"])
    }

    /// Round60：消費券／錢包回贈簡寫入面嘅「回贈」係
    /// 交易名本身，唔係推廣文案；推廣訊號少過兩組先豁免。
    private static func isEWalletShorthand(_ lower: String) -> Bool {
        eWalletKind(in: lower) != nil && promoSignalCount(lower) < 2
    }

    /// Round15：繳付期限通知：「薪俸稅 HKD 8,200，請於 1 月 10 日前繳付」
    /// 「管理費 HKD 2,100，請於月底前繳付」係未俾嘅賬單，唔係支出；
    /// 以前冇「應繳」兩個字就會因為「繳付」方向詞入帳。要有期限字眼
    /// ＋繳付類字眼先算，有明確完成字眼（已繳付…）嗰陣唔適用。
    /// Overnight round30：通用賬單到期寫法一樣係未俾嘅錢——
    /// 「港燈：電費賬單金額為 HKD 518.60，到期日…」「煤氣賬單
    /// 已發出，金額…請準時繳費」「HKBN bill … is due on…」
    /// 「保單將於下月續期，保費…」「保單已失效，欠繳保費…」
    /// 「renewal premium … due on…」以前全部當支出入帳（多數
    /// 連待確認都冇），真繳費嗰陣再入一次雙重計算。另加
    /// 最高罰款（報稅提醒，唔係真罰款）、預估車費（未坐車）、
    /// 結餘不足請增值（未增值）。已扣除／已繳／paid／debited
    /// 等完成字眼豁免，真繳費確認照入；「will be debited」
    /// 另有 amountDueNoticeKeywords 把關，唔受豁免影響。
    private static func isPaymentDueNotice(_ lower: String) -> Bool {
        if containsAny(lower, ["已扣除", "已收取", "已繳", "已付",
                               "繳納成功", "自動扣除", "已成功繳付",
                               "has been paid", "paid via", " paid",
                               "debited", "autopay successful",
                               "payment received", "已存入",
                               "已入賬", "已入帳"]) {
            return false
        }
        if containsAny(lower, ["請於", "須於", "繳付期限", "最後繳付日期",
                               "please pay by", "payment is due"]),
           containsAny(lower, ["繳付", "繳稅", "繳費", "繳納",
                               "付款", "pay"]) {
            return true
        }
        let billWording = containsAny(lower, [
            "賬單", "帳單", "bill", "renewal premium",
            "rates and government rent"])
        let dueWording = containsAny(lower, [
            "到期日", "到期繳款", "到期前繳", "請準時繳",
            "請繳付", "請盡快繳付", "欠繳", "due on",
            "is due", "due 20"])
        if billWording && dueWording {
            return true
        }
        if containsAny(lower, ["保單", "premium", "policy"]),
           containsAny(lower, ["續期", "續保", "已失效",
                               "即將到期", "due on",
                               "請確保戶口結餘充足"]) {
            return true
        }
        if containsAny(lower, [
            "欠繳", "最高罰款", "maximum penalty",
            "預估車費", "預計車費", "estimated fare"]) {
            return true
        }
        // 全形逗號正規化做半形，唔好用連逗號嘅 phrase 對。
        return lower.contains("結餘不足")
            && containsAny(lower, ["請增值", "請充值"])
    }

    /// Overnight round30：金額夾喺動詞同「失敗」中間嘅寫法
    /// （「轉數快轉賬 HK$10,000.00 失敗，戶口結餘不足」）
    /// 唔中 failedTransactionKeywords 嘅連寫複合詞，以前當
    /// 轉賬入帳兼冇待確認。交易動詞＋失敗、冇明確完成字眼
    /// （caller 豁免）就係錢未郁；失敗手續費真收費唔入呢度。
    private static func isGenericFailedTransactionNotice(
        _ lower: String
    ) -> Bool {
        containsAny(lower, ["失敗", "failed"])
            && containsAny(lower, ["轉賬", "轉帳", "付款",
                                   "扣款", "扣賬", "交易",
                                   "繳費", "繳付", "增值",
                                   "充值", "transfer",
                                   "payment"])
            && !containsAny(lower, ["手續費", "失敗費",
                                    "收費", "fee"])
    }

    /// 釣魚／詐騙判斷：點擊連結類字眼，或者凍結／驗證戶口＋連結／登入。
    /// 淨係提「連結」或者「如非本人致電」唔算，唔誤殺真銀行提示。
    private static func isPhishingMessage(_ lower: String) -> Bool {
        if containsAny(lower, [
            "點擊連結", "按此連結", "點擊以下連結", "點撃連結",
            "click here", "click the link", "click link",
            "連結領取", "link to claim"
        ]) {
            return true
        }
        let hasLink = lower.contains("連結") || lower.contains("link")
            || lower.contains("http://") || lower.contains("https://")
        guard hasLink else { return false }
        return containsAny(lower, [
            "凍結", "停用", "suspended", "locked",
            "驗證你的", "驗證閣下", "verify your", "重新登入", "login to verify"
        ])
    }

    /// footer 字眼：parse() 入口先刪走呢啲字眼開始嘅部分，唔係當 OTP 關鍵字。
    private static let footerPhrases = [
        "切勿向任何人透露", "請勿向任何人透露", "do not share", "never share"
    ]

    /// v4.1.8：推廣訊號。任何一個出現＋冇強交易字眼，就當廣告忽略。
    private static let promotionKeywords = [
        "推廣", "廣告", "優惠", "優惠期", "優惠碼", "禮遇", "折扣", "特價",
        "半價", "買一送一", "買二送一", "清貨", "減價",
        "價值高達", "售價", "原價", "低至", "只需", "數量有限", "送完即止",
        "售完即止", "條款及細則", "親臨門市", "立即選購", "立即申請",
        "迎新獎賞", "現金回贈高達", "抽獎", "promotion", "offer",
        // v4.1.19 Mox「四維賺」推廣：消費滿門檻＋賺回贈＋登記參加。
        "消費滿", "賺", "回贈", "立即", "登記", "參加", "條款",
        "借定唔借", "還得到先好借", "現金回贈"
    ]

    /// 推廣訊號分組計數：每組中一個就算一組，避免「優惠／優惠期／
    /// 參加優惠」同一概念重複計。>=2 組先至壓得過泛稱簽賬字眼。
    private static let promoSignalGroups: [[String]] = [
        ["消費滿", "滿額"],
        ["賺", "回贈", "獎賞", "禮遇", "cashback", "earn"],
        ["立即", "登記", "參加", "申請", "register", "join now"],
        ["優惠", "折扣", "特價", "半價", "買一送一", "買二送一", "清貨", "減價", "推廣", "廣告", "promotion", "offer"],
        ["條款", "借定唔借", "還得到先好借", "terms apply"],
        ["數量有限", "送完即止", "售完即止", "親臨門市"],
        ["價值高達", "原價", "低至", "只需"],
        ["抽獎"]
    ]

    private static func promoSignalCount(_ lower: String) -> Int {
        var count = promoSignalGroups.filter { containsAny(lower, $0) }.count
        if containsAny(lower, promoLinkKeywords) { count += 1 }
        if lower.contains("查詢") && lower.contains("取消") { count += 1 }
        return count
    }

    /// 短連結域名（廣告訊息常用）；同推廣訊號一樣，要冇強交易字眼先忽略。
    private static let promoLinkKeywords = [
        "bit.ly", "tinyurl", "t.co/", "shorturl", "reurl.cc"
    ]

    /// 已知外賣平台：方向唔肯定嗰陣當支出＋餐飲，唔當轉賬。
    private static let foodDeliveryMerchantKeywords = [
        "foodpanda", "food panda", "deliveroo", "keeta", "美團外賣",
        // Round45：Uber Eats 係外賣平台唔係的士，唔好俾
        // 商戶表「uber」交通字眼搶做交通。
        "uber eats"
    ]

    /// 已知消費商戶關鍵字：商戶分類表全部關鍵字（餐飲／交通／超市／
    /// 便利店／購物／醫療／家居水電／訂閱／娛樂都係消費），再加表外
    /// 常見網購商戶。商戶名中任何一個，方向唔肯定就當支出。
    private static let knownExpenseMerchantKeywords: [String] =
        merchantCategoryTable.flatMap { $0.1 } + ["amazon", "ikea", "taobao"]

    /// 強轉賬字眼：出現先至可以將已知消費商戶判做轉賬。
    /// 淨係「轉賬」／「轉帳」兩個字唔喺度——銀行通知寫「轉賬 HKD …，
    /// 商戶：Foodpanda」係付款，唔係真轉賬。「轉入」喺 parse() 入面
    /// 只對已知消費商戶生效，唔入呢個表。
    private static let strongTransferKeywords = [
        "轉賬成功", "轉帳成功", "還款"
    ]

    /// 「增值」要增值去呢啲戶口／工具先算強轉賬字眼；
    /// 淨係寫「增值」而商戶係已知消費商戶，當支出。
    private static let topUpAccountKeywords = [
        "戶口", "帳戶", "賬戶", "八達通", "octopus", "樂悠咭", "joyyou", "信用卡", "銀包", "wallet", "apple pay",
        // Round60：增值去 AlipayHK／PayMe／WeChat Pay／電子錢包都係強轉賬。
        "alipayhk", "alipay", "支付寶", "payme", "wechat", "微信支付", "電子錢包", "錢包",
        // Round66：增值去 Tap&Go／BoC Pay／PayPal／八達通銀包都係強轉賬。
        "tap&go", "tap & go", "tap and go", "拍住賞", "boc pay",
        "bocpay", "paypal", "貝寶", "八達通銀包", "octopus wallet"
    ]

    /// 強交易字眼：出現就贏推廣字眼，真收據／真交易照常入帳。
    private static let strongTransactionKeywords = [
        "付款成功", "已付款", "已扣賬", "扣賬", "簽賬", "交易成功",
        "轉賬成功", "轉帳成功", "入賬", "入帳", "收款", "消費成功",
        "已繳付", "繳付成功", "繳費成功", "已繳稅", "繳稅成功",
        "payment successful", "paid successfully", "transaction successful",
        // Round66：沖正／拒付入賬係真交易，贏推廣字眼；
        // Mox「交易已完成並可賺取現金回贈」係已完成消費，
        // 唔係推廣、唔係回贈收入。
        "已沖正", "沖正成功", "拒付成功", "拒付已入賬",
        "交易已完成", "已完成交易"
    ]

    /// 明確已完成交易字眼：推廣訊號再多都贏，照常入帳。
    /// 泛稱「簽賬／扣賬／入賬／收款」唔喺度——推廣文案成日寫
    /// 「用卡簽賬」叫人去消費，唔代表已經發生咗交易。
    private static let explicitCompletedTransactionKeywords = [
        "付款成功", "已付款", "已扣賬", "已扣款", "交易成功", "消費成功",
        "簽賬成功", "已簽賬", "轉賬成功", "轉帳成功", "已入賬", "已入帳",
        "已繳付", "繳付成功", "繳費成功", "已繳費", "已繳稅", "繳稅成功", "扣賬成功",
        // Overnight round89 probe：「已成功繳付」金額／成功
        // 夾喺已同繳付中間，唔中「已繳付」子串，電費將於
        // 下月調整夾今期已成功繳付以前俾應繳判斷吞走。
        "已成功繳付", "成功繳付", "已成功繳費", "成功繳費",
        // Overnight round30：已繳納成功同已繳付一樣係明確完成。
        "已繳納", "繳納成功",
        "還款成功", "已還款", "已還卡數", "還卡數成功", "已清還", "清還成功",
        // Overnight round65：「已扣除成功」同已扣賬一樣係
        // 明確完成（月捐已扣除成功夾下期將扣除，唔好俾
        // 未來扣賬判斷成條吞咗）。
        // Overnight round73：裸「已扣除」一樣係完成（訂座
        // 按金／健身月費已扣除夾下月將扣除，以前俾未來
        // 扣賬判斷吞走）；「充值成功／已充值」同增值成功
        // 一樣係完成（儲值卡充值成功夾積分到期／餘額，
        // 以前俾訂閱到期／純結餘判斷吞走）。
        "已扣除成功", "扣除成功", "已扣除",
        // Overnight round81：「已從戶口扣除」金額／戶口夾
        // 喺已同扣除中間，唔中「已扣除」子串（回贈被撤回
        // 已從戶口扣除以前當推廣忽略）。
        "從戶口扣除", "戶口扣除", "帳戶扣除", "账户扣除",
        "充值成功", "已充值",
        // Round31：已捐款／捐款成功係明確完成，勸捐通知／
        // 推廣判斷唔可以吞咗真捐款確認。
        "已捐款", "捐款成功", "月捐成功", "已月捐",
        // Round32：已賣出／已售出係明確完成，售價通知／
        // 推廣判斷唔可以吞咗真賣出收款確認。
        "已賣出", "賣出成功", "已售出",
        // Round33：已退按金／搬屋完成係明確完成，預算／
        // 報價通知唔可以吞咗真退回／真付款確認。
        "已退按金", "按金已退回", "退按金成功", "搬屋完成",
        "已退款", "退款成功", "已存入", "增值成功", "已增值", "已出糧",
        "正式簽賬", "正式扣賬",
        // Round58：簽帳碌卡找數完成係明確完成，額度截數通知判斷唔可以吞咗真交易。
        "簽帳成功", "已簽帳", "碌卡成功", "找數成功", "已找數",
        "已收款", "payment successful", "paid successfully",
        "transaction successful", "txn approved", "was approved",
        // Round66：沖正／拒付入賬／部分退款／兌現完成係
        // 明確完成，失敗／應繳／釣魚判斷唔可以吞；按金
        // 已退回係真收入，唔俾「酒店按金」失敗字眼吞。
        "已沖正", "沖正成功", "交易已撤銷", "拒付成功",
        "拒付已入賬", "部分退款成功", "已部分退款",
        "兌現成功", "已兌現", "已退回", "退回成功",
        "按金已退回", "chargeback credited",
        "reversal credited", "transaction reversed",
        // Round66 Mox regression：「交易已完成並可賺取
        // 現金回贈，你已在 Hutchison Telecom 消費
        // HKD 148，可獲 1% CashBack」係已完成支出，
        // 回贈未入賬唔可以當收入／推廣忽略。
        "交易已完成", "已完成交易"
    ]

    /// 失敗交易字眼：出現＋冇明確完成字眼就忽略（錢未郁過）。
    private static let failedTransactionKeywords = [
        "付款失敗", "扣賬失敗", "扣款失敗", "轉賬失敗", "轉帳失敗", "交易失敗",
        "未能扣賬", "未能付款", "未能成功扣賬", "退票",
        // Round15：繳稅／供款／薪金入賬失敗以前唔喺表入面，
        // 「自動轉賬繳稅失敗」會當支出、「薪金入賬失敗」會當收入入帳。
        "繳稅失敗", "繳費失敗", "繳付失敗", "扣稅失敗", "供款失敗", "還款失敗",
        // Round31：捐款／月捐扣款失敗錢未郁，唔入帳。
        "捐款失敗", "月捐失敗",
        // Round32：入貨／檔租扣款失敗錢未郁，唔入帳。
        "入貨失敗", "檔租失敗",
        // Round33：搬屋／倉租／退按金失敗錢未郁，唔入帳。
        "搬屋失敗", "倉租失敗", "退按金失敗",
        "入賬失敗", "入帳失敗", "存入失敗", "出糧失敗", "發放失敗",
        // Round59：入票／轉數快失敗錢未郁，唔入帳（退票費真扣賬喺 isBankFeeCharge 豁免）。
        "入票失敗", "轉數快失敗", "fps失敗",
        // Parser round5：交易被拒／超出每日上限
        // （轉數快 x 銀聯每日 HK$10,000）錢未郁，
        // 唔入帳；真付款成功有明確完成字眼豁免。
        "交易被拒", "付款被拒", "超出每日上限",
        "超過每日上限", "超出限額", "超過限額",
        // Round60：錢包增值充值提現失敗錢未郁，唔入帳。
        "增值失敗", "充值失敗", "提現失敗", "自動增值失敗",
        // CI355：派利是失敗／便利店代繳失敗錢未郁。
        "派利是失敗", "利是失敗", "代繳失敗",
        "代繳電費失敗", "代繳水費失敗",
        "退稅失敗", "退款失敗",
        // Round66：沖正／拒付／兌現失敗錢冇返，唔入帳。
        "沖正失敗", "拒付失敗", "兌現失敗",
        "reversal failed", "chargeback failed",
        // Round24：認購／買賣／派息失敗錢未郁，唔入帳。
        "認購失敗", "買入失敗", "賣出失敗", "派息失敗", "成交失敗",
        "payment failed", "autopay failed", "declined",
        // Round16：酒店／租車預授權係凍結額度唔係消費，正式簽賬
        // 之後先入帳；以前預授權當支出、退房再入一次，雙重計算。
        "預授權", "預先授權", "授權凍結", "酒店按金", "按金授權",
        "pre-authorization", "preauthorization", "pre-auth",
        "contribution failed", "credit failed"
    ]

    /// 係咪推廣訊息：推廣關鍵字／短連結／「查詢：…取消：」opt-out footer。
    private static func isPromoMessage(_ lower: String) -> Bool {
        if containsAny(lower, promotionKeywords) { return true }
        if containsAny(lower, promoLinkKeywords) { return true }
        if lower.contains("查詢") && lower.contains("取消") { return true }
        return false
    }

    // Round33 compile-time：closure-append 形式（語意同原本
    // `a + b + c` 串連完全一樣，元素／次序不變），避免長串連
    // 表令 type checker solver timeout。加新表請加多行 append。
    private static let expenseKeywords: [String] = {
        var v: [String] = [
            "簽賬", "消費", "付款", "扣賬", "扣款", "支出", "購物", "繳費", "繳稅",
            "轉出", "提款", "還款", "增值", "交易",
            "purchase", "spent", "debited", "paid", "charged", "withdrawal", "payment", "approved",
            // Round66：沖正／拒付／兌現係交易字眼（方向之後
            // 覆寫，唔好俾純結餘判斷吞咗）。
            "沖正", "拒付", "兌現", "chargeback", "reversal"
            // Round24：投資買賣／費用都係交易字眼（買賣方向之後
            // 覆寫做轉賬，呢度只係唔好俾純結餘判斷吞咗）。
            // Round25：婚禮開支都係交易字眼（方向之後覆寫做支出）。
        ]
        v += investmentBuyKeywords
        v += investmentSellKeywords
        v += investmentFeeKeywords
        v += weddingExpenseKeywords
        v += babyExpenseKeywords
        v += renovationExpenseKeywords
        // Round28：退休供款保費／歡送宴／提取整合都係交易
        // 字眼（方向之後覆寫，呢度只係唔好俾純結餘判斷吞咗）。
        v += retirementExpenseKeywords
        v += retirementSocialKeywords
        v += retirementTransferKeywords
        // Round29：緊急基金存入／提取／捐款都係交易字眼
        // （方向之後覆寫，呢度只係唔好俾純結餘判斷吞咗）。
        v += emergencyFundDepositKeywords
        v += emergencyFundWithdrawalKeywords
        v += emergencyFundNameKeywords
        v += emergencyDonationKeywords
        // Round30：還卡數／貸款供款／財務費用／結餘轉戶
        // 都係交易字眼（方向之後覆寫，呢度只係唔好俾
        // 純結餘判斷吞咗）。
        v += debtCardRepaymentKeywords
        v += debtLoanRepaymentKeywords
        v += debtFeeKeywords
        v += debtBalanceTransferKeywords
        // Round31：捐款／月捐／助養都係交易字眼（方向之後
        // 覆寫，呢度只係唔好俾純結餘判斷吞咗）。
        v += charityExpenseKeywords
        // Round32：入貨／檔租都係交易字眼（方向之後覆寫）。
        v += sideHustleExpenseKeywords
        // Round33：搬屋費／倉租／按金都係交易字眼。
        v += movingExpenseKeywords
        // Round34：簽證費／移民顧問費都係交易字眼。
        v += immigrationExpenseKeywords
        // Round35：院舍月費／暫託費都係交易字眼。
        v += elderlyCareExpenseKeywords
        // Round36：外傭月薪／中介費都係交易字眼。
        v += domesticHelperExpenseKeywords
        // Round37：學校雜費／學校債券都係交易字眼。
        v += schoolExpenseKeywords
        // Round38：殯儀費／龕位費／帛金都係交易字眼。
        v += funeralExpenseKeywords
        // Round39：律師費／訴訟費／法庭罰款都係交易字眼。
        v += legalExpenseKeywords
        // Round40：保費／續保／壽險醫保都係交易字眼。
        v += insuranceExpenseKeywords
        // Round41：健身月費／瑜伽堂／場地租用都係交易字眼。
        v += fitnessExpenseKeywords
        // Round42：工作坊費／興趣堂／營地門票都係交易
        // 字眼。
        v += hobbyExpenseKeywords
        // Round43：餐費／茶餐廳／外賣都係交易字眼。
        v += diningExpenseAllKeywords
        // Round44：買餸／超市街市都係交易字眼。
        v += groceryExpenseAllKeywords
        // Round45：車費／港鐵巴士月票都係交易字眼。
        v += transportExpenseAllKeywords
        // Round46：電費／中電港燈寬頻電話都係交易字
        // 眼。
        v += utilitiesExpenseAllKeywords
        // Round47：購物／崇光京東網購買衫都係交易字
        // 眼。
        v += shoppingExpenseAllKeywords
        // Round48：戲飛／演唱會門票主題公園課金都
        // 係交易字眼。
        v += entertainmentExpenseAllKeywords
        // Round49：剪髮／facial／美甲脫毛都係交易
        // 字眼。
        v += beautyExpenseAllKeywords
        // Round50：睇醫生／診金／藥費／牙醫都係交
        // 易字眼。
        v += medicalExpenseAllKeywords
        // Round51：寵物開支／毛孩／貓糧／獸醫都係
        // 交易字眼。
        v += petExpenseAllKeywords
        // Round52：利是／聚會／派對／送禮都係交易
        // 字眼。
        v += socialExpenseAllKeywords
        // Round53：教育開支／網課／培訓費都係交易
        // 字眼。
        v += educationExpenseAllKeywords
        // Round54：旅行開支／機票／酒店都係交易字
        // 眼（方向之後覆寫做支出）。
        v += travelExpenseAllKeywords
        // Round55：訂閱費／Netflix／iCloud 都係交
        // 易字眼（方向之後覆寫做支出）。
        v += subscriptionExpenseAllKeywords
        // Round56：租金／交租／公屋租金都係交易字眼
        // （方向之後覆寫做支出）。
        v += rentExpenseAllKeywords
        // Round59：銀行收費FPS轉帳都係交易字眼（方向之後覆寫，唔好俾純結餘判斷吞咗低結餘費）。
        v += bankFeesExpenseKeywords
        // Round60：錢包增值提現朋友轉帳都係交易字眼（方向之後覆寫）。
        v += eWalletTransferKeywords
        return v
    }()

    // Round33 compile-time：closure-append 形式（語意同原本
    // `a + b + c` 串連完全一樣，元素／次序不變），避免長串連
    // 表令 type checker solver timeout。加新表請加多行 append。
    private static let incomeKeywords: [String] = {
        var v: [String] = [
            "存入", "入賬", "入帳", "收到", "收款", "退款", "退回", "退稅", "轉入",
            // CI355：裸回贈／cashback 簡寫係收入（植村秀
            // 回贈／賀禮回贈／學費回贈／現金回贈／簽賬回
            // 贈），唔使逐個品牌入表；待領／未領／逾期回
            // 贈通知喺 parse 通知判斷先忽略。
            "回贈", "cashback",
            // Round58 sweep 修 Round57：人工成本／招聘費
            // 回贈係支出退回，捷徑 fallback 當收入。
            "人工成本回贈", "招聘費回贈",
            "到賬", "到帳", "到账", "利息", "tax refund",
            "credited", "received", "refund", "deposited",
            // Round66：沖正／拒付入賬／部分退款係收入字眼
            // （作廢／凍結解除／處理中 looksLikeIncome 先判）。
            "沖正", "交易撤銷", "拒付成功", "拒付入賬", "部分退款",
            "chargeback credited", "reversal credited",
            "transaction reversed", "partial refund"
        ]
        v += salaryKeywords
        v += rentalIncomeKeywords
        v += mortgageCashbackKeywords
        v += investmentIncomeKeywords
        v += weddingIncomeKeywords
        v += babyIncomeKeywords
        v += renovationIncomeKeywords
        v += retirementIncomeKeywords
        v += retirementOtherIncomeKeywords
        // Round29：緊急援助金／基金利息係收入字眼（存入
        // 提取唔入呢度，looksLikeIncome 緊急基金守衛先判）。
        v += emergencyAidKeywords
        v += emergencyFundInterestKeywords
        // Round30：朋友還錢／還款回贈係收入字眼（還卡數
        // 供款費用唔入呢度，looksLikeIncome 債務守衛先判）。
        v += debtIncomeKeywords
        // Round31：收到捐款／籌款收入係收入字眼（捐款支出
        // 唔入呢度，looksLikeIncome 慈善守衛先判）。
        v += charityIncomeKeywords
        // Round32：副業收入係收入字眼（入貨檔租唔入呢度，
        // looksLikeIncome 副業守衛先判）。
        v += sideHustleIncomeKeywords
        // Round33：按金退回係收入字眼（搬屋開支唔入呢度，
        // looksLikeIncome 搬屋守衛先判）。
        v += movingIncomeKeywords
        // Round34：簽證費退款係收入字眼（移民開支唔入
        // 呢度，looksLikeIncome 移民守衛先判）。
        v += immigrationIncomeKeywords
        // Round35：院舍按金退回係收入字眼（護老開支唔
        // 入呢度，looksLikeIncome 護老守衛先判）。
        v += elderlyCareIncomeKeywords
        // Round36：外傭中介費退款係收入字眼（外傭月薪唔
        // 入呢度，looksLikeIncome 外傭守衛先判）。
        v += domesticHelperIncomeKeywords
        // Round37：學校債券退款係收入字眼（學校雜費唔
        // 入呢度，looksLikeIncome 學校守衛先判；學生津
        // 貼經 salaryKeywords 入）。
        v += schoolRefundKeywords
        // Round38：收到帛金／殯儀費退款係收入字眼（殯
        // 儀費唔入呢度，looksLikeIncome 喪禮守衛先判；
        // 殮葬費津貼經 salaryKeywords 入）。
        v += funeralIncomeKeywords
        // Round39：賠償金／和解金／律師費退款係收入字眼
        // （律師費唔入呢度，looksLikeIncome 法律守衛先
        // 判）。
        v += legalIncomeKeywords
        // Round40：保險賠償／理賠／保費退款係收入字眼
        // （保費唔入呢度，looksLikeIncome 保險守衛先
        // 判）。
        v += insuranceIncomeKeywords
        // Round41：健身會籍／堂費退款係收入字眼（月費唔
        // 入呢度，looksLikeIncome 健身守衛先判）。
        v += fitnessIncomeKeywords
        // Round42：工作坊／門票退款係收入字眼（堂費唔
        // 入呢度，looksLikeIncome 興趣守衛先判）。
        v += hobbyIncomeKeywords
        // Round43：餐飲／外賣退款係收入字眼（餐費唔入
        // 呢度，looksLikeIncome 餐飲守衛先判）。
        v += diningIncomeKeywords
        // Round44：超市／買餸退款係收入字眼（買餸唔入
        // 呢度，looksLikeIncome 買餸守衛先判）。
        v += groceryIncomeKeywords
        // Round45：車費／月票退款係收入字眼（車費唔入
        // 呢度，looksLikeIncome 交通守衛先判）。
        v += transportIncomeKeywords
        // Round46：電費／寬頻退款係收入字眼（電費唔入
        // 呢度，looksLikeIncome 水電守衛先判）。
        v += utilitiesIncomeKeywords
        // Round47：購物／退貨退款係收入字眼（購物唔入
        // 呢度，looksLikeIncome 購物守衛先判）。
        v += shoppingIncomeKeywords
        // Round48：戲院／演唱會退款中獎派彩係收入
        // 字眼（門票唔入呢度，looksLikeIncome 娛樂
        // 守衛先判）。
        v += entertainmentIncomeKeywords
        // Round49：美容／剪髮退款回贈係收入字眼
        // （剪髮唔入呢度，looksLikeIncome 美容守衛
        // 先判）。
        v += beautyIncomeKeywords
        // Round50：醫療／診金退款回贈係收入字眼
        // （診金唔入呢度，looksLikeIncome 醫療守
        // 衛先判）。
        v += medicalIncomeKeywords
        // Round51：寵物／貓糧退款回贈係收入字眼
        // （貓糧喺支出表，距離決勝後 parse 寵物守
        // 衛先判）。
        v += petIncomeKeywords
        // Round52：收利是／聚會退款係收入字眼（利
        // 是喺支出表，距離決勝後 parse 社交守衛先
        // 判）。
        v += socialIncomeKeywords
        // Round53：課程培訓退款係收入字眼（課程費
        // 喺支出表，距離決勝後 parse 教育守衛先
        // 判）。
        v += educationIncomeKeywords
        // Round54：機票酒店旅行團退款係收入字眼
        // （機票酒店唔入呢度，looksLikeIncome 旅
        // 行守衛先判）。
        v += travelIncomeKeywords
        // Round55：訂閱退款係收入字眼（訂閱費唔入
        // 呢度，looksLikeIncome 訂閱守衛先判）。
        v += subscriptionIncomeKeywords
        // Round56：租金退款／收租係收入字眼（租金唔
        // 入呢度，looksLikeIncome 租金守衛先判）。
        v += rentIncomeKeywords
        // Round59：入票利息銀行回贈係收入字眼（收費FPS唔入呢度，looksLikeIncome 銀行守衛先判）。
        v += bankFeesIncomeKeywords
        // Round60：消費券回贈入錢包係收入字眼（增值提現唔入呢度，looksLikeIncome 錢包守衛先判）。
        v += eWalletIncomeKeywords
        return v
    }()

    /// 金額附近出現呢啲字，代表嗰個金額係交易金額。
    // Round33 compile-time：closure-append 形式（語意同原本
    // `a + b + c` 串連完全一樣，元素／次序不變），避免長串連
    // 表令 type checker solver timeout。加新表請加多行 append。
    private static let transactionAmountKeywords: [String] = {
        var v: [String] = [
            "簽賬", "消費", "付款", "扣賬", "扣款", "支出", "交易金額", "金額",
            "存入", "入賬", "入帳", "收到", "退款", "繳費", "繳付", "繳稅", "轉賬", "轉帳",
            "供款", "保費", "學費", "差餉", "地租", "管理費", "autopay", "還款", "增值",
            "退稅", "扣除", "扣減", "mpf", "contribution",
            "salaries tax", "tax payment", "income tax",
            "purchase", "spent", "debited", "paid", "charged", "credited",
            "received", "refund", "amount", "payment",
            // Round66：沖正／拒付／部分退款／兌現貼住金額嗰陣
            // 係交易金額，贏結餘字眼。
            "沖正", "拒付", "部分退款", "兌現", "chargeback",
            "reversal", "partial refund",
            // GH326：實付／實收／淨額貼住金額嗰陣係入帳主金額，
            // 要贏遠處「原價」結餘扣分——油站「原價…折扣…
            // 實付 HKD 540 已扣賬」以前主金額分數俾原價拖到
            // ≤0，誤標「金額附近冇交易關鍵字」待確認。
            "實付", "實收", "淨額", "net amount", "net pay"
        ]
        v += salaryKeywords
        v += gigBusinessExpenseKeywords
        v += carExpenseKeywords
        v += homeownerExpenseKeywords
        v += investmentCategoryKeywords
        v += weddingCategoryKeywords
        v += babyCategoryKeywords
        v += renovationCategoryKeywords
        // Round28：退休用詞貼住金額嗰陣係交易金額；提取
        // 金額標籤要贏累算權益結餘字眼。
        v += retirementCategoryKeywords
        v += ["提取金額", "提取總額"]
        // Round29：緊急基金用詞貼住金額嗰陣係交易金額；
        // 存入／提取金額標籤要贏目標／結餘字眼。
        v += emergencyFundCategoryKeywords
        // Round30：債務用詞貼住金額嗰陣係交易金額；還款
        // 總額標籤要贏尚欠結餘字眼。
        v += debtCategoryKeywords
        // Round31：慈善用詞貼住金額嗰陣係交易金額；本月
        // 捐款標籤要贏累計捐款字眼。
        v += charityCategoryKeywords
        // Round32：副業用詞貼住金額嗰陣係交易金額；本月
        // 副業收入標籤要贏累計／目標字眼。
        v += sideHustleCategoryKeywords
        // Round33：搬屋用詞貼住金額嗰陣係交易金額；實退
        // 標籤要贏按金總額／預算字眼。
        v += movingCategoryKeywords
        // Round34：移民用詞貼住金額嗰陣係交易金額；實付
        // 標籤要贏預算／投資額要求字眼。
        v += immigrationCategoryKeywords
        // Round35：護老用詞貼住金額嗰陣係交易金額；自付
        // 額標籤要贏預算／輪候字眼。
        v += elderlyCareCategoryKeywords
        // Round36：外傭用詞貼住金額嗰陣係交易金額；實付
        // 標籤要贏預算／報價字眼。
        v += domesticHelperCategoryKeywords
        // Round37：學校用詞貼住金額嗰陣係交易金額；實付
        // 標籤要贏預算／減免字眼。
        v += schoolCategoryKeywords
        // Round38：喪禮用詞貼住金額嗰陣係交易金額；實
        // 付標籤要贏預算／總額字眼。
        v += funeralCategoryKeywords
        // Round39：法律用詞貼住金額嗰陣係交易金額；實付
        // 標籤要贏預算／索償金額字眼。
        v += legalCategoryKeywords
        // Round40：保險用詞／品牌貼住金額嗰陣係交易金
        // 額；實付標籤要贏保額／預算字眼。
        v += insuranceCategoryKeywords
        // Round41：健身用詞／品牌貼住金額嗰陣係交易金
        // 額；實付標籤要贏預算／會籍總額字眼。
        v += fitnessCategoryKeywords
        // Round42：興趣用詞／品牌貼住金額嗰陣係交易金
        // 額；實付標籤要贏預算／累計開支字眼。
        v += hobbyCategoryKeywords
        // Round43：餐飲用詞／品牌貼住金額嗰陣係交易金
        // 額；實付標籤要贏預算／累計開支字眼。
        v += diningCategoryKeywords
        // Round44：買餸用詞／品牌貼住金額嗰陣係交易金
        // 額；實付標籤要贏預算／累計開支字眼。
        v += groceryCategoryKeywords
        // Round45：交通用詞／品牌貼住金額嗰陣係交易金
        // 額；實付標籤要贏預算／累計開支字眼。
        v += transportCategoryKeywords
        // Round46：水電煤寬頻電話用詞／品牌貼住金額嗰
        // 陣係交易金額；實付標籤要贏預算／累計開支字
        // 眼。
        v += utilitiesCategoryKeywords
        // Round47：購物品零售用詞／品牌貼住金額嗰陣係
        // 交易金額；實付標籤要贏預算／累計開支字眼。
        v += shoppingCategoryKeywords
        // Round48：娛樂用詞／品牌貼住金額嗰陣係交
        // 易金額；實付標籤要贏預算／累計開支字眼。
        v += entertainmentCategoryKeywords
        // Round49：美容用詞／品牌貼住金額嗰陣係交
        // 易金額；實付標籤要贏預算／累計開支字眼。
        v += beautyCategoryKeywords
        // Round50：醫療用詞／機構貼住金額嗰陣係交
        // 易金額；實付標籤要贏預算／累計開支字眼。
        v += medicalCategoryKeywords
        // Round51：寵物用詞／品牌貼住金額嗰陣係交
        // 易金額；實付標籤要贏預算／累計開支字眼。
        v += petCategoryKeywords
        // Round52：社交用詞貼住金額嗰陣係交易金
        // 額；實付標籤要贏預算／累計開支字眼。
        v += socialCategoryKeywords
        // Round53：教育用詞貼住金額嗰陣係交易金
        // 額；實付標籤要贏預算／累計開支字眼。
        v += educationCategoryKeywords
        // Round54：旅行用詞貼住金額嗰陣係交易金
        // 額；預算累計快照喺 balanceKeywords 扣
        // 分。
        v += travelCategoryKeywords
        // Round55：訂閱用詞貼住金額嗰陣係交易金
        // 額；預算累計快照喺 balanceKeywords 扣
        // 分。
        v += subscriptionCategoryKeywords
        // Round56：租金用詞貼住金額嗰陣係交易金額；
        // 預算累計快照喺 balanceKeywords 扣分。
        v += rentCategoryKeywords
        // Round57：人工成本招聘費用詞貼住金額嗰陣係
        // 交易金額；預算累計快照喺 balanceKeywords
        // 扣分。
        v += salaryCategoryKeywords
        // Round58：信用卡用詞貼住金額嗰陣係交易金額；還款金額標籤要贏最低還款結欠字眼。
        v += creditCardCategoryKeywords
        // Round59：銀行收費FPS入票利息用詞貼住金額嗰陣係交易金額；低結餘費金額標籤要贏結餘字眼。
        v += bankFeesCategoryKeywords
        // Round60：電子錢包用詞貼住金額嗰陣係交易金額；增值金額標籤要贏錢包結餘字眼。
        v += eWalletCategoryKeywords
        return v
    }()

    /// 金額附近出現呢啲字，代表嗰個金額係結餘／可用額／應繳額，唔好揀。
    private static let balanceKeywords = [
        "結餘", "餘額", "可用額度", "可用結餘", "可用餘額", "信用額度",
        "可用信用額", "信用額", "可用限額", "結欠", "尚欠",
        // Parser round5：每日／每筆上限係限額快照
        // （轉數快 x 銀聯每日 HK$10,000），唔好揀
        // 上限金額當交易金額。
        "每日上限", "每筆上限", "交易上限", "上限金額",
        "每日限額", "交易限額", "daily limit",
        "transaction limit",
        "最低還款", "最低付款", "應繳",
        "balance", "available", "credit limit", "available credit",
        "outstanding", "minimum payment", "amount due", "total due",
        "payment due", "statement balance",
        "（約", "(約", "約等值", "approx", "原交易", "original amount",
        // GH326：原價係參考價唔係實付額，貼住金額嗰陣
        // 要扣分——以前只喺有實付標籤先扣，「已付款
        // HKD 160（原價 HKD 200），商戶：莎莎」原價額
        // 靠商戶名 after 加分贏咗實付額。
        "原價",
        // Round16：折合／等值港幣係等值金額唔係交易主金額，扣分等
        // 外幣原額贏出（實際港幣另外抽做 hkdMinor）。
        "折合", "等值", "equivalent", "converted",
        // Round23：尚欠／未償還本金、貸款結餘係結欠唔係供款金額，
        // 唔好揀幾百萬尚欠本金當每月供款入帳。
        "未償還", "貸款結餘", "按揭結餘", "尚欠本金", "貸款額",
        "outstanding principal", "loan balance",
        // Round24：持倉市值／證券結餘／購買力係資產快照，
        // 唔係交易金額，唔好揀幾十萬市值當買入入帳。
        "持倉市值", "市值", "證券結餘", "投資結餘", "可用資金",
        "購買力", "孖展額度", "portfolio value", "market value",
        "buying power",
        // Round28：強積金累算權益係資產快照，唔係提取金額，
        // 唔好揀成個戶口權益當提取入帳。
        "累算權益", "accrued benefits",
        // Round29：緊急基金目標金額／儲蓄目標係未存嘅錢，
        // 唔好揀目標當存入入帳（結餘本身已喺上面）。
        "目標金額", "儲蓄目標", "emergency fund goal",
        // Round30：尚欠結餘／貸款結欠／卡數結欠係欠款
        // 快照，唔係今期還款金額，唔好揀成筆結欠當
        // 供款入帳（結欠／尚欠本身已喺上面）。
        "尚欠結餘", "貸款結欠", "卡數結欠", "未償還結餘",
        "債務結餘", "結欠金額", "尚欠金額",
        // Round31：累計捐款／捐款總額／籌款目標係快照／
        // 目標，唔係今期捐款金額，唔好揀累計數當月捐入帳。
        "累計捐款", "捐款總額", "年度捐款", "累計善款",
        "籌款目標", "捐款目標",
        // Round32：副業收入目標／預計收益／累計副業收入
        // 係目標快照，唔好揀目標數當今期收入入帳。
        "副業收入目標", "預計副業收入", "預計收益",
        "累計副業收入", "副業收入總額", "上架售價",
        // Round33：搬屋預算／報價／累計搬屋開支／按金
        // 總額係預算快照，唔好揀預算數當今期搬屋費入帳。
        "搬屋預算", "預計搬屋費", "搬屋報價",
        "累計搬屋開支", "搬屋開支總額", "按金總額",
        // Round34：移民預算／報價／投資額要求／資金證明／
        // 累計移民開支係預算快照，唔好揀預算數當今期
        // 簽證費入帳。
        "移民預算", "預計移民費", "移民報價",
        "累計移民開支", "移民開支總額", "投資額要求",
        "資金證明要求", "存款要求",
        // Round35：護老預算／院舍報價／累計護老開支係
        // 預算快照，唔好揀預算數當今期院舍月費入帳。
        "護老預算", "預計院舍費", "院舍報價",
        "累計護老開支", "護老開支總額", "累計院舍開支",
        // Round36：外傭預算／中介報價／累計外傭開支係
        // 預算快照，唔好揀預算數當今期外傭月薪入帳。
        "外傭預算", "預計外傭開支", "外傭中介報價",
        "累計外傭開支", "外傭開支總額", "累計家傭開支",
        // Round37：學校預算／預計學費／學費減免額／累計
        // 學校開支係預算快照，唔好揀預算數當今期學校
        // 雜費入帳。
        "學校預算", "預計學費", "學費預算",
        "累計學校開支", "學校開支總額", "學費減免額",
        // Round38 compile sweep 修 Round37：雜費預算／
        // 累計雜費／學費報價快照唔好揀做交易金額。
        "學校雜費預算", "累計學校雜費", "學費報價",
        // Round38：喪禮預算／殯儀報價／喪禮總額／累計
        // 喪禮開支係預算快照，唔好揀預算數當今期殯儀
        // 費入帳。
        "喪禮預算", "殯儀預算", "預計喪禮開支",
        "殯儀報價", "喪禮總額", "殯儀總額",
        "累計喪禮開支", "喪禮開支總額",
        "殯儀費預算", "喪禮費報價", "累計殯儀費",
        // Round39 compile sweep：龕位預算／墓地報價／
        // 喪宴預算／累計帛金快照唔好揀做交易金額。
        "龕位費預算", "墓地報價", "喪宴預算", "累計帛金",
        // Round39：法律預算／律師報價／索償金額／累計法
        // 律開支係預算快照，唔好揀預算數當今期律師費
        // 入帳。
        "法律預算", "預計律師費", "律師報價",
        "索償金額", "申索金額", "追討金額",
        "累計法律開支", "法律開支總額",
        "律師費預算", "累計律師費", "訴訟預算",
        "法律總額", "訴訟總額", "律師費總額",
        // Round40 compile sweep：累計賠償金／調解仲裁
        // 預算快照唔好揀做交易金額。
        "累計賠償金", "累計調解費", "調解費預算",
        "仲裁費預算", "訴訟費預算",
        // Round40：保額／保障額／現金退保價值／保費總
        // 額／累計保費／保險預算報價／理賠金額係快照，
        // 唔好揀保額幾百萬當保費入帳。
        "保險預算", "預計保費", "保費報價",
        "保險報價", "保額", "投保額", "保障額",
        "受保額", "保障金額", "現金價值",
        "退保價值", "保單價值", "理賠金額",
        "累計保費", "保費總額", "保險總額",
        "預計紅利", "sum insured", "cash value",
        "surrender value", "claim amount",
        // Round41 compile sweep 修 Round40：累計／預計／
        // 待收賠償同續保車保報價快照唔好揀做交易金額。
        "累計賠償", "累計理賠", "預計賠償",
        "預計理賠", "待收賠償", "待收理賠",
        "續保報價", "車保報價", "保費逾期",
        // Round41：健身預算／會籍總額／累計健身開支係
        // 快照，唔好揀預算數當今期月費入帳。
        "健身預算", "預計健身費", "健身報價",
        "會籍報價", "累計健身開支", "健身開支總額",
        "累計運動開支", "運動開支總額", "會籍總額",
        "預繳會費總額", "健身總額", "運動總額",
        // Round42 sweep：逾期／待繳／續會報價／待收退
        // 款快照唔好揀做交易金額。
        "健身月費逾期", "會費逾期", "續會報價",
        "待收健身退款", "待收會籍退款",
        "累計瑜伽開支", "預計瑜伽費",
        // Round42：興趣預算／工作坊報價／累計興趣開支
        // 係預算快照，唔好揀預算數當今期堂費入帳。
        "興趣預算", "預計興趣費", "工作坊報價",
        "鋼琴堂報價", "累計興趣開支", "興趣開支總額",
        "興趣總額", "累計工作坊開支",
        // Round43：餐飲預算／到會報價／累計餐飲開支係
        // 預算快照，唔好揀預算數當今期餐費入帳。
        "餐飲預算", "預計餐費", "餐廳報價",
        "到會報價", "累計餐飲開支", "餐飲開支總額",
        "餐飲總額", "累計飲食開支", "餐費總額",
        "伙食總額", "待收餐飲退款",
        // Round44：超市買餸預算／報價／累計買餸開支係
        // 預算快照，唔好揀預算數當今期買餸入帳。
        "超市預算", "買餸預算", "預計買餸",
        "超市報價", "累計買餸開支", "買餸開支總額",
        "超市開支總額", "買餸總額", "超市總額",
        "待收超市退款", "免費送貨門檻",
        // Round45：交通車費預算／報價／累計交通開支係
        // 預算快照，唔好揀預算數當今期車費入帳。
        "交通預算", "車費預算", "預計車費",
        "月票報價", "累計交通開支", "交通開支總額",
        "車費開支總額", "車費總額", "交通總額",
        "待收車費退款", "交通補貼未領取",
        // Round46：水電預算／報價／累計水電開支係預算
        // 快照，唔好揀預算數當今期電費入帳。
        "水電預算", "電費預算", "預計電費",
        "寬頻報價", "累計水電開支", "水電開支總額",
        "電費開支總額", "電費總額", "水電總額",
        "待收電費退款", "電費補貼未領取",
        // Round47 sweep：待收寬頻水費退款／累計寬頻電
        // 話費開支／補貼待領快照唔好揀做交易金額。
        "待收寬頻退款", "待收水費退款",
        "累計寬頻開支", "寬頻開支總額", "寬頻總額",
        "累計電話費開支", "電話費總額",
        "累計煤氣費開支", "煤氣費總額",
        "電費補貼待領", "電費退款待收",
        "寬頻退款待收",
        // Round47：購物預算／報價／累計購物開支係預算
        // 快照，唔好揀預算數當今期購物入帳。
        "購物預算", "網購預算", "預計購物",
        "累計購物開支", "購物開支總額",
        "購物總額", "網購總額", "待收購物退款",
        "購物車總額", "服飾預算", "累計網購開支",
        // Round48 sweep：退款待收／津貼待領／累計服
        // 飾化妝品電器開支快照唔好揀做交易金額。
        "購物退款待收", "網購退款待收", "退貨待收",
        "購物津貼待領", "購物補貼待領",
        "累計服飾開支", "服飾總額",
        "累計化妝品開支", "化妝品總額",
        "累計電器開支", "電器總額",
        // Round48：娛樂預算／累計娛樂開支係預算快
        // 照，唔好揀預算數當今期門票入帳。
        "娛樂預算", "戲飛預算", "預計娛樂",
        "累計娛樂開支", "娛樂開支總額",
        "娛樂總額", "演唱會總額", "待收戲院退款",
        "免費門票", "累計戲飛開支",
        // Round49 sweep：退款待收／津貼待領／累計
        // 演唱會課金開支快照唔好揀做交易金額。
        "戲院退款待收", "演唱會退款待收",
        "門票退款待收", "娛樂津貼待領",
        "娛樂補貼待領", "累計演唱會開支",
        "演唱會開支總額", "累計課金開支",
        "課金總額", "主題公園預算", "課金預算",
        // Round49：美容預算／累計美容開支係預算快
        // 照，唔好揀預算數當今期剪髮入帳。
        "美容預算", "剪髮預算", "預計美容",
        "累計美容開支", "美容開支總額",
        "美容總額", "剪髮總額", "待收美容退款",
        "免費facial", "累計剪髮開支",
        "美容退款待收", "美容津貼待領",
        "美容補貼待領", "累計facial開支",
        "facial開支總額", "facial預算",
        // Round50 sweep：退款待收／津貼待領申請中
        // ／累計美甲脫毛開支快照唔好揀做交易金額。
        "facial退款待收", "美甲退款待收",
        "脫毛退款待收", "理髮津貼待領",
        "美容津貼申請中", "待收美容補貼",
        "美甲預算", "脫毛預算",
        "累計美甲開支", "累計脫毛開支",
        "美甲總額", "脫毛總額",
        // Round50：醫療預算／累計醫療開支係預算快
        // 照，唔好揀預算數當今期診金入帳。
        "醫療預算", "診金預算", "預計醫療",
        "累計醫療開支", "醫療開支總額",
        "醫療總額", "診金總額", "待收醫療退款",
        "免費體檢", "累計診金開支",
        "醫療退款待收", "醫療津貼待領",
        "醫療補貼待領", "累計藥費開支",
        "藥費開支總額", "藥費預算",
        // Round51 sweep：退款待收／津貼申請中／累
        // 計牙醫體檢開支快照唔好揀做交易金額。
        "藥費退款待收", "牙醫退款待收",
        "住院退款待收", "體檢退款待收",
        "醫療津貼申請中", "待收醫療補貼",
        "牙醫預算", "體檢預算", "住院預算",
        "累計牙醫開支", "累計體檢開支",
        "牙醫總額", "體檢總額",
        // Round51：寵物預算／累計寵物開支係預算快
        // 照，唔好揀預算數當今期貓糧入帳。
        "寵物預算", "貓糧預算", "預計寵物",
        "累計寵物開支", "寵物開支總額",
        "寵物總額", "貓糧總額", "待收寵物退款",
        "免費寵物美容", "累計貓糧開支",
        "寵物退款待收", "寵物津貼待領",
        "寵物補貼待領", "累計獸醫開支",
        "獸醫開支總額", "獸醫預算",
        // Round52 sweep：毛孩預算／累計毛孩開支快
        // 照唔好揀做交易金額。
        "毛孩預算", "累計毛孩開支",
        "毛孩開支總額", "毛孩總額",
        "寵物退款待收", "絕育預算",
        // Round52：社交預算／累計社交開支係預算快
        // 照，唔好揀預算數當今期利是入帳。
        "社交預算", "利是預算", "聚會預算",
        "預計社交", "累計社交開支",
        "社交開支總額", "社交總額",
        "累計利是開支", "利是總額",
        "待收利是", "利是待領",
        "社交退款待收", "聚會退款待收",
        "免費派對", "累計聚會開支",
        "聚會開支總額", "派對預算",
        // Round53 sweep：送禮生日禮物團年飯聚餐預
        // 算／累計派對送禮開支快照唔好揀做交易金
        // 額。
        "送禮預算", "生日禮物預算",
        "團年飯預算", "聚餐預算",
        "累計派對開支", "累計送禮開支",
        "派對開支總額", "送禮總額",
        // Round53：教育預算／累計教育開支係預算快
        // 照，唔好揀預算數當今期課程費入帳。
        "教育預算", "培訓預算", "進修預算",
        "課程預算", "預計教育開支",
        "累計教育開支", "教育開支總額",
        "教育總額", "累計培訓開支",
        "培訓總額", "待收教育退款",
        "教育退款待收", "課程退款待收",
        "教育津貼待領", "免費課程",
        "累計課程開支", "課程總額",
        // Round54 sweep：網課教材講座預算／累計開
        // 支／津貼待領申請中快照唔好揀做交易金
        // 額。
        "網課預算", "教材預算", "講座預算",
        "累計網課開支", "累計教材開支",
        "網課總額", "教材總額", "免費網課",
        "教育津貼申請中", "培訓津貼申請中",
        "待收培訓津貼", "教育補貼待領",
        "進修津貼待領", "網課退款待收",
        "教材退款待收",
        // Round54：旅行預算／累計旅行開支係預算快
        // 照，唔好揀預算數當今期機票酒店入帳。
        "旅行預算", "旅遊預算", "機票預算",
        "酒店預算", "預計旅行開支",
        "累計旅行開支", "旅行開支總額",
        "旅行總額", "累計旅遊開支", "旅遊總額",
        "待收旅行退款", "旅行退款待收",
        "機票退款待收", "酒店退款待收",
        "旅遊津貼待領", "免費旅行",
        "累計機票開支", "機票總額",
        "累計酒店開支", "酒店總額",
        // Round55 sweep：旅行團住宿訂房郵輪預算
        // 累計／津貼申請中快照唔好揀做交易金額。
        "旅行團預算", "住宿預算", "訂房預算",
        "郵輪預算", "累計旅行團開支",
        "旅行團總額", "住宿總額",
        "旅遊津貼申請中", "旅行津貼申請中",
        "出差津貼申請中", "待收出差津貼",
        "旅遊補貼待領", "旅行團退款待收",
        "住宿退款待收",
        // Round55：訂閱預算／累計訂閱開支／免費試
        // 用／即將續訂快照唔好揀做交易金額。
        "訂閱預算", "串流預算", "預計訂閱開支",
        "累計訂閱開支", "訂閱開支總額", "訂閱總額",
        "待收訂閱退款", "訂閱退款待收",
        "訂閱津貼待領", "免費試用", "免費訂閱",
        "即將續訂", "續訂提醒", "累計串流開支",
        "串流總額",
        // Round56：租金預算／累計租金開支／欠租快照
        // 唔好揀做交易金額。
        "租金預算", "租屋預算", "房租預算",
        "預計租金", "累計租金開支", "累計交租",
        "租金開支總額", "租金總額", "交租總額",
        "待收租金退款", "租金退款待收",
        "租金津貼待領", "欠租", "拖欠租金",
        "免租期", "加租通知", "續租通知",
        // Round57：薪金預算／累計薪金／加薪花紅通
        // 知快照唔好揀做交易金額。
        "薪金預算", "工資預算", "花紅預算",
        "預計薪金", "預計花紅", "累計薪金",
        "累計工資", "薪金總額", "工資總額",
        "花紅總額", "待收薪金", "薪金待領",
        "花紅待領", "加薪通知", "減薪通知",
        "花紅通知", "未出糧", "欠薪",
        // Round58 sweep：薪金通知快照唔好揀做交易金額。
        "薪金通知", "工資通知", "月薪通知",
        "雙糧通知", "獎金通知", "津貼通知",
        "職津通知", "日薪通知", "出糧通知",
        "人工成本通知",
        // Round59：累計銀行收費／利息總額快照唔好揀做交易金額。
        "累計銀行收費", "銀行收費總額", "累計利息",
        "利息總額", "累計回贈",
        // Round58：累計簽賬／積分結餘快照唔好揀做交易金額。
        "累計簽賬", "簽賬總額", "本期簽賬",
        "積分結餘", "可用積分", "信用額度"
    ]

    private static let knownMerchants = [
        "百佳", "惠康", "MTR", "港鐵", "八達通", "Octopus",
        "麥當勞", "Starbucks", "星巴克", "7-Eleven", "Circle K",
        "莎莎", "萬寧", "屈臣氏", "Amazon", "Netflix", "Spotify",
        "Foodpanda", "Food Panda", "Deliveroo", "Keeta", "Uber", "HKTVmall",
        "大家樂", "大快活", "美心", "IKEA", "Uniqlo", "淘寶",
        "KFC", "吉野家", "譚仔", "一蘭", "元氣壽司", "爭鮮",
        "Pacific Coffee", "茶餐廳", "壽司", "拉麵", "快餐", "外賣",
        "九巴", "城巴", "新巴", "電車", "渡輪", "天星", "的士",
        "小巴", "停車場", "隧道", "油站", "一田", "AEON", "759",
        "Market Place", "City'super", "大生", "UNY", "OK 便利店",
        // Round62：便利店俗稱／藥妝複合簡寫，冇商戶標籤都抽到。
        "OK便利店", "OK 便利店", "CircleK", "7仔", "便利店代繳", "萬寧藥房",
        "屈臣氏藥房", "藥妝店", "藥妝", "遊戲點數卡", "點數卡",
        // Round63：生活服務簡寫，冇商戶標籤都抽到。
        "自助洗衣", "洗衣店", "洗衣服務", "乾洗店", "乾洗",
        "熨衫", "快遞費", "速遞費", "寄件費", "寄包裹",
        "郵寄費", "香港郵政", "順豐寄件", "寄快遞",
        "鎖匠", "開鎖費", "換門鎖", "配鎖匙", "爆水喉",
        "水喉匠", "通馬桶", "通渠費", "洗冷氣", "郵費",
        "豐澤", "百老匯", "醫院", "診所", "藥房", "中電", "港燈",
        "煤氣", "水務", "戲院", "拼多多", "便利店", "香港寬頻", "數碼通",
        "CLP POWER", "TOWNGAS", "HK ELECTRIC", "HONG KONG ELECTRIC", "HKBN",
        "WELLCOME", "PARKNSHOP", "WATSONS", "MANNINGS", "SASA", "FORTRESS",
        "KMB", "CITYBUS", "街市", "稅務局", "差餉", "幼稚園", "牙醫",
        // Round9 expand 2：連鎖名＋泛稱，冇商戶標籤嗰陣都抽到商戶。
        "翠華", "蘭芳園", "華嫂冰室", "冰室", "燒味", "粉麵", "南記粉麵",
        "壽司郎", "千兩", "韓燒", "炑八", "牛角", "火鍋", "牛大人", "海底撈",
        "咖啡", "貢茶", "喜茶", "天仁茗茶", "手搖", "超市", "佳寶食品",
        "優品360", "蘇寧", "電器", "宜家家居", "實惠家居", "傢俬", "迪卡儂",
        "誠品書店", "書店", "玩具反斗城", "玩具", "寵物店", "寵物", "MCL戲院",
        "KTV", "Neway", "健身中心", "舒適堡", "美容院", "髮型屋", "理髮店",
        "中醫", "物理治療", "余仁生", "華潤堂", "位元堂",
        // Round15：強積金受託人／積金易／地政總署，冇商戶標籤都抽到商戶，
        // 唔使筆筆強積金供款都待確認。淨係「強積金供款入賬」冇受託人名
        // 就維持未知商戶＋待確認（入 MPF 戶口唔係銀行現金收入，要用戶核對）。
        "宏利強積金", "友邦強積金", "永明強積金", "滙豐強積金", "恒生強積金",
        "中銀保誠強積金", "信安強積金", "富達強積金", "景順強積金",
        "東亞強積金", "積金易", "地政總署", "差餉物業估價署",
        // Round18：寵物連鎖／獸醫／美容，冇商戶標籤都抽到商戶，
        // 方向唔肯定嗰陣當支出（knownExpenseMerchant 跟分類表關鍵字）。
        "Q-PETS", "Whiskers N Paws", "寵物國度", "寵物城",
        "愛護動物協會", "SPCA", "城大動物醫療中心", "動物醫院",
        "獸醫診所", "寵物美容", "貓糧訂購", "貓糧", "狗糧",
        "小佩", "Petkit", "Pets Central", "Creature Comforts",
        // Round19：長者照顧／醫療／樂悠咭，冇商戶標籤都抽到
        // 商戶，方向唔肯定嗰陣當支出（樂悠咭增值上面已先判
        // 轉賬，唔會因為呢度變支出）。
        "樂悠咭", "護老院", "安老院", "老人院", "平安鐘",
        "長者中心", "長者健康中心", "陪診", "助聽器", "輪椅",
        "覆診", "急症室", "身體檢查", "長者醫療券", "孝親費",
        "家用", "成人尿片", "營養奶粉",
        // Round20：學生開支／學生八達通，冇商戶標籤都抽到
        // 商戶，方向唔肯定嗰陣當支出（學生八達通增值上面已
        // 先判轉賬，唔會因為呢度變支出）。
        "學生八達通", "校服", "教科書", "補習社", "功課輔導",
        "考評局", "校巴", "午膳費", "學生宿舍", "考試費",
        // GH354：雅思／托福考試簡寫冇商戶標籤都抽到，
        // 正規化返「考試費」（見 canonicalMerchantName），
        // 唔跌未知商戶（run354 Round34 紅）。
        "雅思考試費", "雅思考試", "托福考試費", "托福考試",
        "IELTS考試費", "TOEFL考試費",
        "零用錢", "畢業袍", "交流團",
        // Round21：自由工作收入／營運開支，冇商戶標籤都抽到
        // 商戶，方向唔肯定嗰陣收入詞當收入、開支詞當支出。
        "兼職收入", "自由工作收入", "稿費", "版稅", "平台結算",
        "車手收入", "送遞員收入", "設計費", "顧問費", "平台抽佣",
        "商業登記", "會計師", "共享工作空間", "利得稅",
        "自僱強積金", "Lalamove", "GoGoX", "Upwork", "Fiverr",
        "HelloToby", "Canva", "Figma", "廣告費", "推廣費",
        "外判費", "包裝物料", "審計費", "工作室租金", "攝影器材",
        // Round22：車主養車開支，冇商戶標籤都抽到商戶，方向
        // 唔肯定嗰陣當支出（未繳通知上面已先忽略，唔會因為
        // 呢度提早入帳）。
        "Shell", "Caltex", "Esso", "Sinopec", "中石化", "Tesla",
        "易通行", "快易通", "運輸署", "牌費", "車保", "汽車保險",
        "驗車", "車房", "洗車", "汽車美容", "月租車位", "停車費",
        "泊車費", "隧道費", "充電樁", "電動車充電", "定額罰款",
        "違例泊車", "拖車", "租車", "車貸", "供車", "輪胎", "車胎",
        // Round23：業主／按揭開支，冇商戶標籤都抽到商戶，方向
        // 唔肯定嗰陣當支出（未繳通知／批核放款上面已先忽略，
        // 收租／按揭回贈係收入方向詞，唔會因為呢度變支出）。
        "供樓", "按揭供款", "按揭還款", "按揭保險", "按揭利息",
        "樓按", "物業管理費", "物業管理公司", "業主立案法團",
        "維修基金", "強制驗樓", "大廈維修", "家居保險", "火險",
        "裝修費", "裝修工程", "家居維修", "地產佣金", "印花稅",
        "買樓律師費", "收租", "租金收入", "按揭回贈", "轉按回贈",
        "HKMC", "香港按揭證券",
        // Round24：投資收入／費用／買賣簡寫同證券行，冇商戶
        // 標籤都抽到商戶（股價提示／未成交委託上面已先忽略，
        // 唔會因為呢度入帳）。
        "股息", "派息", "買入股票", "賣出股票", "月供股票",
        "月供基金", "認購新股", "新股退款", "贖回基金",
        "定期存款", "證券佣金", "存倉費", "孖展利息",
        "富途證券", "moomoo", "老虎證券", "盈透證券",
        "耀才證券", "輝立證券", "致富證券", "華盛證券",
        "長橋證券", "iBond", "綠色債券",
        // Round25：婚禮開支／禮金簡寫，冇商戶標籤都抽到商戶，
        // 方向唔肯定嗰陣開支當支出、禮金收入當收入（預算／
        // 報價／每圍價上面已先忽略，唔會因為呢度入帳）。
        "婚宴訂金", "婚宴尾款", "酒席訂金", "酒席尾款", "婚宴",
        "酒席", "婚紗攝影", "婚禮攝影", "婚紗", "婚戒", "對戒",
        "過大禮", "聘禮", "嫁妝", "龍鳳鐲", "喜帖", "喜餅",
        "回禮", "新娘化妝", "姊妹裙", "婚車租賃", "婚車",
        "證婚律師費", "結婚註冊費", "婚姻登記費", "婚姻登記",
        "婚禮統籌", "婚禮佈置", "蜜月旅行", "蜜月",
        "禮金收入", "收到人情", "人情", "禮金", "賀禮",
        // Round26：育兒開支／生育津貼簡寫，冇商戶標籤都抽
        // 到商戶，方向唔肯定嗰陣開支當支出、津貼當收入
        // （預算／報價／未付通知上面已先忽略）。
        // 貓／狗奶粉要排喺奶粉之前抽，唔好抽走「貓」字
        // 變超市奶粉（分類跟 Round18 歸雜費）。
        "貓奶粉", "狗奶粉",
        "奶粉", "尿片", "嬰兒用品", "母嬰用品", "嬰兒車",
        "安全座椅", "童裝", "產檢", "母嬰健康院", "分娩費",
        "託嬰費", "託嬰", "育嬰園", "playgroup", "陪月費",
        "陪月", "月子中心", "百日宴", "滿月酒", "出生登記費",
        "生育津貼", "育兒津貼", "新生嬰兒獎勵金",
        "Mothercare", "荷花親子",
        // Round27：裝修工程／傢俬建材／津貼簡寫，冇商戶
        // 標籤都抽到商戶，方向唔肯定嗰陣開支當支出、津貼
        // 當收入（預算／報價／合約總額／貸款批核上面已先
        // 忽略）。長複合詞同位置揀較長嗰個，唔會抽走
        // 「裝修訂金」剩「裝修」。
        "裝修訂金", "裝修尾款", "裝修期款", "全屋裝修",
        "室內設計費", "室內設計", "泥水費", "泥水工程",
        "油漆工程", "木工費", "水電工程", "防水工程",
        "廚房翻新", "浴室翻新", "全屋翻新", "訂造廚櫃",
        "訂造衣櫃", "冷氣安裝", "除甲醛", "入伙清潔",
        "裝修公司", "訂造傢俬", "窗簾", "燈飾", "建材",
        "五金店", "裝修津貼", "裝修資助", "裝修貸款還款",
        "裝修",
        // Round28：退休收入／供款保費／提取整合／歡送宴
        // 簡寫，冇商戶標籤都抽到商戶，方向唔肯定嗰陣收入
        // 詞當收入、開支詞當支出、提取整合當轉賬（預算／
        // 報價／申請審批上面已先忽略）。長複合詞同位置揀
        // 較長嗰個，唔會抽走「香港年金保費」剩「年金」。
        "公務員退休金", "每月退休金", "退休金供款",
        "退休金提取", "退休金", "長俸",
        "香港年金保費", "香港年金派發", "香港年金",
        "年金派發", "每月年金", "年金保費", "年金",
        "可扣稅自願性供款", "自願性供款", "退休儲蓄供款",
        "強積金分期提取", "強積金提取", "強積金整合",
        "公積金提取", "安老按揭月入", "退休歡送宴",
        "退休禮物", "高齡津貼", "長者生活津貼",
        // Round29：緊急基金存入／提取／援助／利息／捐款
        // 簡寫，冇商戶標籤都抽到商戶，存入提取當轉賬、
        // 援助利息當收入、捐款當支出（目標／預算／申請
        // 審批上面已先忽略）。長複合詞同位置揀較長嗰個，
        // 唔會抽走「存入緊急基金」剩「緊急基金」。
        "存入緊急基金", "撥入緊急基金", "緊急基金存入",
        "提取緊急基金", "緊急基金提取", "動用緊急基金",
        "存入應急基金", "提取應急基金", "存入緊急儲備",
        "提取緊急儲備", "存入備用金", "提取備用金",
        "緊急基金利息", "緊急基金捐款", "緊急援助金",
        "緊急救濟金", "緊急基金", "應急基金", "緊急儲備",
        "應急儲備", "緊急備用金", "應急錢", "備用金",
        "Emergency Fund",
        // Round30：還卡數／貸款供款／財務費用簡寫，冇
        // 商戶標籤都抽到商戶，還卡數當轉賬、供款費用當
        // 支出（批核放款／到期未繳通知上面已先忽略）。
        // 唔加「信用卡還款」：HSBC信用卡還款商戶維持
        // 未知＋待確認（既有規格）。
        "私人貸款還款", "私人貸款供款", "個人貸款還款",
        "稅務貸款還款", "學生貸款還款", "財務公司還款",
        "結餘轉戶還款", "貸款還款", "貸款供款", "債務償還",
        "分期付款", "分期供款", "信用卡分期", "免息分期",
        "財務費用", "循環利息", "現金透支利息", "遲繳費",
        "逾期還款費", "貸款利息", "分期手續費",
        "還卡數", "找卡數", "繳付卡數", "清還卡數",
        "卡數還款", "結餘轉戶", "債務重組",
        "朋友還錢", "還款回贈", "卡數",
        // Round31：慈善機構／捐款簡寫，冇商戶標籤都抽到
        // 商戶，方向唔肯定嗰陣捐款當支出、收到捐款當收入
        // （籌款目標／勸捐／收據通知上面已先忽略）。長複合
        // 詞同位置揀較長嗰個，唔會抽走「慈善捐款」剩「捐款」。
        "慈善捐款", "可扣稅捐款", "賑災捐款", "賣旗捐款",
        "助養兒童", "步行籌款", "慈善晚宴", "慈善義賣",
        "收到捐款", "捐款收入", "捐款退款", "籌款收入",
        "善款收入", "收到善款",
        // 機構醫院／學校全名要贏機構短名，醫療／學費按
        // 性質分，唔好抽走「明愛」變慈善捐款。
        "明愛醫院", "東華醫院", "仁濟醫院", "博愛醫院",
        "保良局幼稚園", "東華三院安老院",
        "公益金", "香港紅十字會", "紅十字會", "樂施會",
        "世界宣明會", "宣明會", "無國界醫生", "救世軍",
        "保良局", "東華三院", "仁愛堂", "奧比斯",
        "綠色和平", "世界自然基金會", "惜食堂", "食物銀行",
        "保護遺棄動物協會", "兒童癌病基金", "香港癌症基金會",
        "匡智會", "協康會", "香港盲人輔導會", "明愛",
        "月捐", "捐款", "助養", "賣旗", "善款",
        "Oxfam", "World Vision", "Red Cross",
        "Community Chest", "Salvation Army", "Greenpeace",
        "Caritas", "Orbis", "WWF",
        // Round32：副業收入／入貨檔租簡寫，冇商戶標籤都
        // 抽到商戶，方向唔肯定嗰陣收入詞當收入、開支詞
        // 當支出（目標／預計／售價通知上面已先忽略）。長
        // 複合詞同位置揀較長嗰個，唔會抽走「副業收入」
        // 剩「副業」、「入貨成本」剩「入貨」。
        "副業收入", "二手轉賣收入", "轉賣收入", "轉售收入",
        "二手賣出收入", "賣出收入", "代購收入", "團購收入",
        "市集收入", "擺檔收入", "手作收入", "手工藝收入",
        "寄賣收入", "廣告收益", "頻道收益", "直播打賞",
        "補習收入", "教琴收入", "寵物托管收入", "放狗收入",
        "出租相機收入", "出租器材收入",
        "副業開支", "副業成本", "入貨成本", "入貨費",
        "市集檔租", "攤位租金", "攤位費", "擺檔費",
        "寄賣佣金", "平台手續費", "順豐寄貨", "順豐速運",
        "寄貨運費", "代購成本", "團購成本", "手作材料",
        "副業", "入貨", "檔租", "Carousell", "旋轉拍賣",
        // Round33：搬屋／迷你倉／按金簡寫，冇商戶標籤都
        // 抽到商戶，方向唔肯定嗰陣開支詞當支出、按金退回
        // 當收入（預算／報價／未退通知上面已先忽略）。長
        // 複合詞同位置揀較長嗰個，唔會抽走「租金按金」
        // 剩「按金」、「退租按金退回」剩「退租按金」。
        "搬屋開支", "搬屋費用", "搬屋公司", "搬屋費",
        "搬遷費", "搬運費", "傢俬搬運",
        "迷你倉租金", "迷你倉", "租倉費", "倉租",
        "租金按金", "租屋按金", "上期按金", "兩按一上",
        "地產佣金", "租約登記費", "打釐印費",
        "水電煤轉名費", "轉名費", "開戶按金",
        "寬頻搬遷費", "寬頻搬遷", "交吉清潔", "退租清潔",
        "棄置傢俬", "傢俬棄置", "吊運費",
        "搬屋紙箱", "搬屋保險",
        "退租按金退回", "按金退回", "退回按金",
        "退租按金", "押金退回", "收到租客按金",
        "搬屋", "搬運", "租倉", "按金", "押金",
        // Round34：移民／簽證／護照簡寫，冇商戶標籤都抽
        // 到商戶，方向唔肯定嗰陣開支詞當支出、簽證費退款
        // 當收入（預算／報價／審批中通知上面已先忽略）。
        // 長複合詞同位置揀較長嗰個，唔會抽走「簽證費退款」
        // 剩「簽證費」、「移民顧問費」剩「移民」。
        "移民開支", "移民費用", "移民顧問費", "移民律師費",
        "移民申請費", "移民體檢費", "移民體檢",
        "簽證申請費", "簽證費退款", "簽證費", "簽證續期",
        "工作簽證", "學生簽證", "配偶簽證", "受養人簽證",
        "醫療附加費退款", "醫療附加費",
        "高才通申請", "優才計劃", "專才計劃",
        "永居申請", "居留權申請", "入境處收費",
        "護照續期費", "護照續期", "護照換領", "特區護照",
        "身份證換領", "身份證補領", "補領身份證",
        "良民證", "無犯罪紀錄證明", "公證費", "文件公證",
        "學歷認證費", "移民費退款",
        "移民顧問費退款", "移民律師費退款",
        "移民申請費退款",
        "移民", "簽證", "護照",
        // Round35：護老／院舍／社區照顧簡寫，冇商戶標籤
        // 都抽到商戶，方向唔肯定嗰陣開支詞當支出、院舍
        // 按金退回當收入（預算／報價／輪候通知上面已先
        // 忽略）。長複合詞同位置揀較長嗰個，唔會抽走
        // 「院舍按金退回」剩「按金」、「社區照顧服務券」
        // 剩「社區照顧」。
        "護老開支", "長者照顧開支", "長者照顧費",
        "院舍按金退回", "院舍按金退款", "院舍按金",
        "院舍月費退款", "院舍月費", "院舍費退款",
        "社區照顧服務券", "社區照顧券", "社區照顧服務",
        "長者日間照顧", "日間照顧中心",
        "暫託宿位", "長者暫託", "暫託服務", "喘息服務",
        "護養院", "認知障礙症", "認知障礙", "腦退化",
        "護老者支援", "照顧者支援", "居家安老",
        "長期護理", "輔具租借", "護理床", "氧氣機",
        // Round36 compile sweep 修 Round35：護老費／院舍
        // 費用／暫託費／扶手安裝／認知訓練簡寫以前冇商戶
        // 抽取，裸訊息跌做未知商戶＋待確認。
        "護老費", "院舍費用", "暫託費", "扶手安裝",
        "認知訓練", "防褥瘡床褥",
        "院舍", "社區照顧", "護老",
        // Round36：外傭月薪／中介費／退款簡寫，冇商戶
        // 標籤都抽到商戶，方向唔肯定嗰陣開支詞當支出、
        // 中介費退款當收入（預算／報價／審批中通知上面
        // 已先忽略）。長複合詞同位置揀較長嗰個，唔會抽走
        // 「外傭中介費退款」剩「外傭」、「外傭膳食津貼」
        // 剩「外傭」。
        "外傭開支", "家傭開支", "工人姐姐開支",
        "外傭中介費退款", "家傭中介費退款",
        "外傭機票退款", "外傭保險退款",
        "外傭簽證費退款", "外傭費退款",
        "外傭月薪", "外傭薪金", "家傭月薪",
        "工人姐姐月薪", "姐姐月薪", "姐姐人工",
        "外傭膳食津貼", "家傭膳食津貼",
        "外傭伙食津貼",
        "外傭中介費", "家傭中介費", "僱傭中心",
        "外傭保險", "家傭保險",
        "外傭簽證費", "家傭簽證費", "外傭工作簽證",
        "工人姐姐機票", "外傭回鄉機票",
        "外傭來港機票", "外傭機票", "姐姐機票",
        "外傭驗身費", "外傭醫療費",
        "外傭合約認證", "外傭合約公證",
        "外傭長期服務金", "家傭長期服務金",
        "外傭遣散費", "外傭代通知金",
        "外傭年假補償", "姐姐假期補償",
        "外傭利是", "姐姐花紅",
        "僱員再培訓徵款", "外傭徵款",
        "鐘點工", "鐘點傭工",
        // Round37 compile sweep 修 Round36：工資／人工／
        // 膳食費／保費／驗身／遣散／代通知／年假補償／
        // 退回退款簡寫以前只抽到裸「外傭／家傭」做商戶。
        "外傭工資", "外傭人工", "家傭人工",
        "姐姐薪金", "傭工月薪", "傭工薪金", "傭工人工",
        "工人姐姐膳食", "外傭膳食費", "家傭膳食費",
        "傭工中介費", "工人姐姐中介費",
        "外傭中介", "家傭中介", "外傭續約費", "外傭續約",
        "傭工保險", "工人姐姐保險",
        "外傭保費", "家傭保費",
        "傭工簽證費", "傭工簽證", "工人姐姐簽證",
        "家傭機票", "傭工機票", "外傭返鄉機票",
        "外傭驗身", "家傭驗身", "姐姐驗身費",
        "家傭醫療費", "外傭身體檢查", "外傭疫苗費",
        "家傭合約認證", "領事館合約認證",
        "姐姐長期服務金", "傭工長期服務金",
        "外傭遣散費", "家傭遣散費",
        "外傭代通知金", "家傭代通知金",
        "外傭年假補償", "家傭年假補償",
        "外傭假期補償", "外傭休息日補償",
        "家傭利是", "姐姐利是", "外傭花紅", "外傭獎金",
        "僱傭徵款", "外傭按金", "家傭按金",
        "外傭住宿費", "外傭交通費", "外傭培訓費",
        "鐘點家傭", "鐘點清潔",
        "外傭中介費退回", "家傭中介費退回",
        "外傭機票退回", "外傭保險退回",
        "外傭簽證費退回",
        "外籍家庭傭工", "家庭傭工",
        "工人姐姐", "菲傭", "印傭", "泰傭", "緬傭",
        "傭工", "家傭", "外傭",
        // Round37：學校雜費／債券／家教會／津貼簡寫，
        // 冇商戶標籤都抽到商戶，方向唔肯定嗰陣開支當
        // 支出、退款津貼當收入（預算／未繳／審批中通
        // 知上面已先忽略）。長複合詞同位置揀較長嗰個，
        // 唔會抽走「學校債券退款」剩「學校債券」、「學
        // 費津貼」剩「學費」。唔加裸「學校」：學校飯堂
        // 唔可以抽做學校商戶變教育。
        "學校開支", "學校雜費退款", "學校雜費",
        "學校債券退款", "學校債券", "學校提名權",
        "提名權費", "家教會費", "家長教師會費",
        "校友會費", "學生津貼", "上網費津貼",
        "持續進修基金資助", "持續進修基金發還",
        "學費津貼", "學費退款", "留位費退款",
        "聯招申請費", "毅進文憑學費", "應用教育文憑學費",
        "小一註冊費", "中一註冊費", "學位申請費",
        "學校午膳費", "訂飯費", "校巴費退款", "校巴費",
        "午膳費退款", "校鞋", "學生手冊",
        "朗誦節報名費", "音樂節報名費", "校際比賽報名費",
        "陸運會費", "校隊費", "樂團費", "模擬試費",
        "公開試報名費", "文憑試報名費", "劍橋英語考試費",
        "鋼琴考試費", "成績表副本費", "在學證明費",
        "學童牙科保健費", "學生健康服務費",
        "暑期班", "升小一預備班", "奧數班", "寫作班",
        "足球班", "專科補習", "網上補習", "補習月費",
        "直資學校學費", "私立學校學費", "國際學校學費",
        "學校繳費", "校園繳費", "學校冷氣費",
        "特定用途費", "堂費", "圖書費", "學校活動費",
        "學校薪金", "教師薪金", "學費",
        // Round38 compile sweep 修 Round37：退回複合詞／
        // 津貼獎學金／裸陸運會模擬試暑期課程等簡寫以前
        // 只抽到短詞（學費退回抽「學費」）或者抽唔到。
        "學校雜費退回", "學費退回", "留位費退回",
        "校巴費退回", "家教會費退款", "家教會費退回",
        "訂飯費退款", "訂飯費退回", "暑期班退款",
        "暑期班退回", "提名權退款", "提名權退回",
        "學校按金退回", "學校按金退款", "補習費退款",
        "補習費退回", "學校保險費", "學校保險",
        "學校按金", "學童牙科費", "朗誦節費",
        "音樂節費", "校際比賽費", "陸運會", "水運會",
        "模擬試", "公開試", "文憑試", "暑期課程",
        "幼小銜接", "補習費", "家教會", "校友會",
        "開學津貼", "學童津貼", "車船津貼",
        "學生資助", "助學金",
        // GH336：「書簿津貼／獎學金」唔入 knownMerchants
        // ——Round20 規格係泛稱收入名唔係商戶，裸訊息
        // 「獎學金／書簿津貼 HKD … 已入賬」要跌未知商
        // 戶＋待確認（分類方向照跟薪金關鍵字）；Round38
        // sweep 加咗入表之後抽到做商戶，唔使核對。有
        // 「商戶：」標籤照抽標籤名，唔受影響。
        // Round38：喪禮開支／收到帛金／殮葬費津貼簡
        // 寫，冇商戶標籤都抽到商戶，方向唔肯定嗰陣開
        // 支當支出、收到帛金津貼當收入（預算／報價／
        // 未繳通知上面已先忽略）。長複合詞同位置揀較長
        // 嗰個，唔會抽走「殯儀費退款」剩「殯儀費」、
        // 「殮葬費津貼」剩「殮葬費」、「收到帛金」剩
        // 「帛金」。唔加裸「喪禮／殯儀」：喪禮預算唔可
        // 以抽做商戶（通知上面已忽略，雙重保險）。
        "喪禮開支", "白事開支", "殯葬開支",
        "殯儀費退款", "喪禮費退款", "殯儀訂金退款",
        "龕位退款", "墓地退款", "骨灰龕退款",
        "收到帛金", "帛金收入",
        "殯儀費退回", "喪禮費退回", "龕位退回",
        "墓地退回", "骨灰龕退回", "殯儀訂金退回",
        "殮葬費津貼", "喪葬津貼", "殮葬補助",
        "殯儀費", "喪禮費", "殯葬費", "殮葬費",
        "喪葬費", "帛事費", "喪禮訂金", "殯儀訂金",
        "龕位訂金", "墓地訂金", "喪禮尾款", "殯儀尾款",
        "殯儀館", "殯儀公司", "靈堂租用",
        "棺木費", "壽衣", "遺體接送費", "遺體防腐費",
        "火葬費", "火化費", "土葬費", "墓地費",
        "墓碑費", "墓地管理費", "骨灰龕位", "骨灰龕",
        "龕位費", "龕位年費", "骨灰位費", "骨灰盅",
        "靈位費", "靈位年費", "牌位費", "祖先牌位",
        "花圈費", "花圈", "帛金", "吉儀",
        "喪禮回禮", "香燭", "紙紮", "祭品",
        "拜祭用品", "掃墓祭品", "打齋費", "打齋",
        "超度法事", "破地獄", "喪宴", "纓紅宴",
        "解穢酒", "死亡登記費", "死亡證副本費",
        "龕位申請費", "墓地申請費",
        "生前殯儀契約", "預繳殯儀費", "殯儀計劃",
        "恩恤金", "撫恤金", "殯儀館薪金",
        // Round39 compile sweep 修 Round38：靈位／花圈
        // ／火葬費退款退回、收帛金帛金退回、守夜出殯
        // 入殮遺體化妝、棺木長生店靈堂告別式、花牌香
        // 燭紙紮祭品法事誦經、喪假薪酬、殮葬津貼補助
        // 簡寫以前只抽到短詞或者抽唔到商戶。
        "靈位退款", "靈位退回", "花圈退款", "花圈退回",
        "火葬費退款", "火葬費退回", "殯儀退款",
        "喪禮退款", "喪禮訂金退款", "喪禮訂金退回",
        "收帛金", "帛金退款", "帛金退回",
        "骨灰龕申請費", "火葬許可證費",
        "守夜費", "出殯費", "入殮費", "遺體化妝費",
        "棺木", "長生店", "靈堂費", "告別式場地費",
        "花牌費", "香燭費", "紙紮費", "祭品費",
        "法事費", "誦經費", "喪假薪酬",
        "殮葬津貼", "喪葬補助", "殮葬費補助",
        "綜援殮葬費", "龕位管理費", "墓園管理費",
        // Round39：法律開支／賠償金和解金簡寫，冇商戶標
        // 籤都抽到商戶，方向唔肯定嗰陣開支當支出、賠償
        // 金當收入（預算／報價／未繳／索償通知上面已先
        // 忽略）。長複合詞同位置揀較長嗰個，唔會抽走
        // 「律師費退款」剩「律師費」、「支付賠償金」剩
        // 「賠償金」、「法律顧問費」剩「法律」。唔加裸
        // 「法律／法庭」：法律預算唔可以抽做商戶（通知
        // 上面已忽略，雙重保險）。
        "法律開支", "法律費用", "法律諮詢費",
        "法律顧問費", "律師費退款", "律師費退回",
        "法律費用退款", "法庭費退款", "訴訟費退款",
        "保釋金退回", "保釋金退款",
        "收到賠償金", "賠償金收入", "收到和解金",
        "和解金收入", "訟費補償", "收回訟費",
        "支付和解金", "支付賠償金", "賠償支出",
        "收到遺產", "遺產收入",
        "律師費", "法律費", "事務律師費", "大律師費",
        "出庭費", "聆訊費", "律師訂金", "律師尾款",
        "離婚律師費", "遺囑律師費", "遺囑費",
        "平安紙費", "持久授權書費", "遺產承辦費",
        "訴訟費", "訟費", "法庭費", "法庭登記費", "入稟費",
        "遺囑認證費", "離婚呈請費", "律師信費", "平安紙",
        "小額錢債審裁處", "勞資審裁處", "法庭罰款",
        "調解費", "仲裁費", "法援分擔費",
        "法律援助分擔費", "法律援助費", "法援費",
        "法律援助申請費", "保釋金", "破產呈請費",
        "合約審閱費", "宣誓費", "律師樓", "律師行",
        "賠償金", "和解金", "律師薪金", "法律顧問收入",
        // Round40 compile sweep 修 Round39：退回／退款
        // 複合詞、法律諮詢顧問、律師會年費、離婚家事訴
        // 訟、審裁處法院費、調解仲裁員費、保釋擔保金、
        // 清盤呈請、律師薪金複合詞、法援資助遺贈簡寫以
        // 前只抽到短詞或者抽唔到商戶（律師費收入抽做律
        // 師費、離婚訴訟費抽做訴訟費）。
        "法庭費退回", "訴訟費退回", "調解費退款",
        "調解費退回", "仲裁費退款", "仲裁費退回",
        "法律費用退回", "法律費退款", "法律費退回",
        "法律顧問費退款", "法律顧問費退回",
        "律師訂金退款", "律師訂金退回",
        "律師尾款退款", "律師尾款退回",
        "遺囑費退款", "遺囑費退回", "平安紙費退款",
        "法援分擔費退款", "法援分擔費退回",
        "收賠償金", "收和解金",
        "法律諮詢", "法律顧問", "法律訂金",
        "律師會年費", "律師會費",
        "離婚訴訟費", "家事訴訟費", "撫養權訴訟費",
        "立遺囑費", "授權書費", "遺產管理費",
        "遺產律師費", "小額錢債費", "勞資審裁處費",
        "土地審裁處費", "家事法庭費", "區域法院費",
        "高等法院費", "裁判法院費", "法庭收費",
        "申索費", "法庭傳票費", "傳票費",
        "強制令申請費", "禁制令申請費",
        "調解員費", "仲裁員費", "和解律師費",
        "支付訟費", "訟費支出", "訟費收入",
        "保釋擔保金", "法庭保釋金", "破產申請費",
        "清盤呈請費", "合約律師費", "監誓費",
        "聲明書費", "律師工資", "律師人工",
        "律師津貼", "律師收入", "律師費收入",
        "法律服務收入", "法律顧問費收入",
        "法援資助", "法律援助資助", "收到遺贈",
        "遺贈收入", "賠償收入", "和解收入",
        // Round40：保險開支／賠償退款／品牌簡寫，冇商
        // 戶標籤都抽到商戶，方向唔肯定嗰陣開支當支出、
        // 賠償退款當收入（預算／報價／保額／未繳通知上
        // 面已先忽略）。長複合詞同位置揀較長嗰個，唔會
        // 抽走「醫療保險賠償」剩「醫療保險」、「友邦保
        // 險」剩「友邦」、「保費退款」剩「保費」。唔加
        // 裸「平安／眾安／滙豐」：平安紙／眾安銀行／滙
        // 豐銀行唔可以抽做保險商戶；唔加 AIG／QBE／
        // MSIG：campaign 等英文子字串會誤抽。
        "醫療保險賠償", "人壽保險賠償",
        "家居保險賠償", "寵物保險賠償",
        "保險賠償", "危疾賠償", "理賠金",
        "索償賠付", "保費退款", "保費退回",
        "保險費退款", "車保退款", "退保金",
        "滿期金", "期滿金", "生存金", "保單紅利",
        "保險佣金", "保險代理佣金", "保險經紀佣金",
        "醫療保險", "住院保險", "危疾保險",
        "自願醫保", "旅遊保險", "意外保險",
        "儲蓄保險", "投資相連保險", "投連險",
        "終身壽險", "定期壽險", "人壽保險",
        "責任保險", "勞工保險", "僱員補償保險",
        "團體保險", "商舖保險", "寵物保險",
        "學生保險", "癌症保險", "長期護理保險",
        "生育保險", "孕婦保險", "合資格延期年金",
        "扣稅年金", "延期年金保費",
        "首期保費", "續保費", "投保申請費",
        "保費", "保險費", "壽險", "醫保", "危疾",
        "保單", "續保", "投保費", "保險",
        "友邦保險", "友邦", "宏利保險", "宏利",
        "保誠保險", "保誠", "永明金融", "永明",
        "富衛保險", "富衛", "安盛保險", "安盛",
        "蘇黎世保險", "蘇黎世", "保柏", "信諾",
        "滙豐人壽", "恒生保險", "藍十字",
        "中國人壽", "國壽", "平安保險", "中國平安",
        "保泰", "眾安保險", "萬通保險", "富通保險",
        "忠意保險", "大都會人壽", "安達保險",
        "安聯保險", "東京海上", "中銀人壽",
        "中銀保險", "大新保險", "東亞人壽",
        "永隆保險", "泰康人壽",
        "AIA", "Manulife", "Prudential", "Sun Life",
        "FWD", "AXA", "Zurich", "Bupa", "Cigna",
        "HSBC Life", "Blue Cross", "China Life",
        "Bowtie", "OneDegree", "MetLife", "Chubb",
        "Allianz", "Tokio Marine", "BOC Life",
        "VHIS", "QDAP", "Insurance",
        // Round41 compile sweep 修 Round40：退回／退款
        // 複合詞、保險顧問經紀代理費、保險薪金複合詞、
        // 團體醫療保險、續期附加保費、退保退款理賠款保
        // 單派息、住院醫療意外賠償、收保險賠償以前只抽
        // 到短詞或者抽唔到商戶（車保退回抽做車保、保險
        // 顧問費抽做保險、退保退款抽唔到）。
        "車保退回", "醫療保險退款", "醫療保險退回",
        "寵物保險退款", "寵物保險退回",
        "家居保險退款", "家居保險退回",
        "旅遊保險退款", "旅遊保險退回",
        "人壽保險退款", "人壽保險退回",
        "意外保險退款", "意外保險退回",
        "學生保險退款", "學生保險退回",
        "學校保險退款", "學校保險退回",
        "保險顧問費", "保險經紀費", "保險代理費",
        "保險工資", "保險收入", "保險員工薪金",
        "理財顧問佣金", "團體醫療保險",
        "續期保費", "附加保費", "保費徵費",
        "保單行政費", "復效保費", "退保退款",
        "理賠款", "保單派息", "住院賠償",
        "醫療賠償", "意外賠償", "收到保險賠償",
        "收保險賠償",
        // Round41：健身品牌／月費堂費／康文署場地／賽事
        // 報名／退款簡寫，冇商戶標籤都抽到商戶，方向唔
        // 肯定嗰陣開支當支出、退款當收入（預算／報價／
        // 未繳／免費試玩通知上面已先忽略）。長複合詞同位
        // 置揀較長嗰個，唔會抽走「健身月費退款」剩「健
        // 身月費」、「私人教練費」剩「私人教練」。唔加裸
        // 「Pure／Physical」：英文形容詞／物理治療唔可以
        // 抽做健身商戶。
        "健身月費退款", "健身會籍退款", "會籍退款",
        "瑜伽堂退款", "場地租用退款", "馬拉松報名退款",
        "健身教練收入", "私人教練收入", "瑜伽導師收入",
        "健身津貼", "運動津貼",
        "Pure Fitness", "Pure Yoga", "Physical Fitness",
        "Anytime Fitness", "24/7 Fitness", "GO24 Fitness",
        "Fitness First", "Snap Fitness", "CrossFit", "F45",
        "健身中心", "健身室", "健身月費", "健身年費",
        "健身會籍", "健身入會費", "健身登記費", "健身試堂",
        "瑜伽堂費", "瑜伽堂", "瑜伽月費", "普拉提堂費",
        "普拉提堂", "私人教練費", "私人教練",
        "健身教練費", "健身教練", "康文署", "SmartPLAY",
        "體育館", "羽毛球場", "網球場", "壁球場",
        "游泳池入場費", "泳池門票", "馬拉松報名費",
        "馬拉松報名", "渣打馬拉松", "越野跑報名",
        "攀石場", "泰拳館", "保齡球場", "溜冰場",
        "運動治療", "健身教練課程", "瑜伽導師課程",
        "健身保險", "游泳班",
        "健身用品", "運動用品", "瑜伽墊", "蛋白粉",
        "運動鞋", "健身", "瑜伽", "普拉提", "運動開支",
        // Round42 compile sweep 修 Round41：健身退回複
        // 合詞／存入到帳轉入供應商簡寫以前只抽到短詞或
        // 者抽唔到商戶（健身月費退回抽做健身月費）。
        "健身月費退回", "健身會籍退回", "會籍退回",
        "會費退回", "瑜伽堂退回", "瑜伽退回",
        "普拉提退回", "私人教練退回", "教練費退回",
        "場地租用退回", "馬拉松報名退回",
        // Round42 compile sweep 修 Round41：健身年費退
        // 款／普拉提私人教練康文署退款、場地租用費／健
        // 身堂費按金預繳／會籍費續會費／游泳池門票、健
        // 身工資收入教練佣金、兒童瑜伽班以前只抽到短詞
        // 或者抽唔到商戶（普拉提退款抽做普拉提、場地租
        // 用費抽唔到）。
        "健身年費退款", "健身年費退回",
        "普拉提退款", "私人教練退款",
        "康文署退款", "康文署退回",
        "收到健身退款", "收健身退款",
        "場地租用費", "健身堂費", "健身按金",
        "健身預繳", "會籍費", "續會費",
        "游泳池門票", "泳池入場費",
        "瑜伽導師費", "健身顧問費",
        "健身工資", "健身收入", "教練佣金",
        "健身佣金", "健身室薪金",
        "兒童瑜伽班", "兒童健身班",
        "兒童攀石班",
        // Round42：興趣品牌／工作坊堂費／營地門票／退
        // 款簡寫，冇商戶標籤都抽到商戶，方向唔肯定嗰陣
        // 開支當支出、退款當收入（預算／報價／免費工作
        // 坊通知上面已先忽略）。長複合詞同位置揀較長嗰
        // 個，唔會抽走「工作坊退款」剩「工作坊」、「鋼
        // 琴堂費」剩「鋼琴」。唔加裸「興趣／音樂／咖
        // 啡」：興趣班教育、咖啡餐飲唔可以抽做興趣商
        // 戶。
        "工作坊退款", "工作坊退回", "興趣堂退款",
        "陶藝工作坊退款", "鋼琴堂退款", "鋼琴堂退回",
        "營地費退款", "營地費退回", "門票退款",
        "門票退回", "興趣導師收入", "鋼琴老師收入",
        "教琴收入", "工作坊收入", "興趣津貼",
        "通利琴行", "柏斯琴行", "Tom Lee Music",
        "Parsons Music", "毅成戶外", "RC Outfitters",
        "Protrek", "探險家戶外", "萬成攝影",
        "陶藝工作坊", "花藝工作坊", "烹飪工作坊",
        "烘焙工作坊", "畫畫工作坊", "手作工作坊",
        "模型工作坊", "木工工作坊", "園藝工作坊",
        "工作坊費", "工作坊", "興趣堂費", "興趣堂",
        "興趣開支", "鋼琴堂費", "鋼琴堂", "結他堂",
        "小提琴堂", "音樂堂", "舞蹈堂", "書法堂",
        "咖啡拉花堂", "品酒會", "圍棋會費",
        "露營營地費", "營地費", "行山團費",
        "釣魚船費", "潛水體驗", "衝浪體驗",
        "密室逃脫", "劇本殺", "桌遊cafe", "夾公仔",
        "博物館門票", "展覽門票", "演奏會門票",
        "音樂會門票", "演唱會門票",
        "鋼琴導師課程", "品酒課程", "咖啡師課程",
        "鋼琴班", "興趣班", "舞蹈班", "畫班",
        "婚禮攝影費", "樂器保險", "興趣保險",
        "興趣用品", "樂器", "鋼琴", "結他",
        "小提琴", "相機", "鏡頭", "帳篷",
        "露營用品", "行山鞋", "魚竿", "畫具",
        "黑膠唱片", "耳機", "盆栽", "模型",
        // Round43：餐飲品牌／菜式餐種／退款簡寫，冇商
        // 戶標籤都抽到商戶，方向唔肯定嗰陣開支當支
        // 出、退款當收入（預算／報價／免費試食通知上
        // 面已先忽略）。長複合詞同位置揀較長嗰個，唔
        // 會抽走「外賣退款」剩「外賣」、「太興退款」
        // 剩「太興」。唔加裸「酒／茶／飯」：酒牌雜
        // 費、茶葉購物、學校飯堂唔可以抽做餐飲商戶。
        "餐飲退款", "餐飲退回", "外賣退款",
        "外賣退回", "餐費退款", "太興退款",
        "訂枱訂金退款", "訂枱訂金", "餐廳訂金",
        "餐廳收入", "廚師收入", "侍應收入",
        "餐飲津貼", "膳食津貼", "餐廳入貨",
        "食材入貨", "餐廳租金", "餐廳人工",
        "食肆牌照", "餐飲牌照", "酒牌",
        "太興", "敏華", "添好運", "一點心",
        "點點心", "鼎泰豐", "利苑", "稻香",
        "蓮香樓", "陸羽茶室", "富臨", "潮庭",
        "鴻星", "十二味", "傷心酸辣粉", "星林居",
        "蘇媽蘇媽", "錦麗", "韓珍", "新麻蒲",
        "安平燒肉", "敘敘苑", "牛繁", "牛陣",
        "溫野菜", "大滾友", "小龍坎", "呷哺呷哺",
        "麥文記", "劉森記", "甘牌燒鵝", "一樂燒鵝",
        "龍門冰室", "紅茶冰室", "金華冰室",
        "澳洲牛奶公司", "義順牛奶公司", "許留山",
        "鮮芋仙", "佳佳甜品", "松記糖水",
        "霸王茶姬", "蜜雪冰城", "食其家", "松屋",
        "摩斯漢堡", "快樂蜂", "必勝客", "達美樂",
        "大排檔", "茶樓", "酒家", "菜館",
        "私房菜", "廚師發辦", "點心", "飲茶",
        "糖水", "甜品", "燒肉", "奶茶", "麵包店",
        "蛋糕店", "餅店", "酒吧", "盆菜", "到會",
        "餐券", "食券", "餐飲券", "餐費",
        "伙食費", "餐飲開支", "飲食開支", "外食",
        "早餐", "午餐", "晚餐", "下午茶", "宵夜",
        "茶芥", "加一服務費", "餐廳服務費",
        "餐廳", "酒樓", "食肆", "買餸", "餸菜",
        "廚具", "餐具", "咖啡豆", "茶葉", "酒舖",
        "烹飪班", "廚藝課程", "壽宴", "生日宴",
        // Round44：買餸品牌／街市檔口／食材日用品／退
        // 款簡寫，冇商戶標籤都抽到商戶，方向唔肯定嗰陣
        // 開支當支出、退款當收入（預算／報價／免費送貨
        // 門檻通知上面已先忽略）。長複合詞同位置揀較長
        // 嗰個，唔會抽走「超市退款」剩「超市」、「菜
        // 檔收入」剩「菜檔」。唔加裸「蛋／米／油」：蛋
        // 撻餐飲、米線餐飲、油站交通唔可以抽做買餸商
        // 戶。
        "超市退款", "超市退回", "買餸退款",
        "買餸退回", "百佳退款", "惠康退款",
        "街市退款", "超市收入", "菜檔收入",
        "肉檔收入", "買餸津貼", "超市入貨",
        "街市檔租", "超市租金", "超市人工",
        "Fusion", "Taste", "Great Food Hall",
        "家興超市", "家興", "士多", "Ztore",
        "pandamart", "Apita", "菜檔", "肉檔",
        "魚檔", "海鮮檔", "生果檔", "豆腐檔",
        "雜貨店", "糧油店", "凍肉店", "菜市場",
        "買餸錢", "超市開支", "買餸開支",
        "超市送貨費", "超市會員費", "超市禮券",
        "蔬菜", "生果", "水果", "豬肉", "牛肉",
        "雞肉", "海鮮", "鮮魚", "雞蛋", "牛奶",
        "食米", "調味料", "醬油", "罐頭食品",
        "急凍食品", "餅乾", "零食", "日用品",
        "廁紙", "紙巾", "洗潔精", "洗衣液",
        "牙膏", "洗頭水", "沐浴露", "清潔用品",
        // Round45：日常交通品牌／車費月票／退款簡寫，
        // 冇商戶標籤都抽到商戶，方向唔肯定嗰陣開支當支
        // 出、退款補貼當收入（預算／報價／免費乘車通知
        // 上面已先忽略）。長複合詞同位置揀較長嗰個，唔
        // 會抽走「車費退款」剩「車費」、「交通補貼」剩
        // 「交通費」。唔加裸「車／票」：婚車社交、門票
        // 娛樂唔可以抽做交通商戶。
        "救護車費", "救護車",
        "車費退款", "車費退回", "月票退款",
        "月票退回", "交通補貼", "車船津貼",
        "的士司機收入", "巴士司機收入",
        "港鐵全月通", "港鐵都會票", "九巴月票",
        "電車月票", "天星小輪月票", "的士車租",
        "輕鐵", "龍運巴士", "嶼巴", "專線小巴",
        "紅色小巴", "綠色小巴", "天星小輪",
        "新渡輪", "珀麗灣客運", "街渡", "金巴",
        "高鐵", "機場巴士", "跨境巴士",
        "穿梭巴士", "接駁巴士", "共享單車",
        "飛的", "HKTaxi", "車費", "交通費",
        // Round46 compile sweep 修 Round45：品牌退款／
        // 退回、工資佣金、租金津貼複合詞簡寫要抽到成
        // 個商戶（以前「港鐵退款」抽剩「港鐵」、「小巴
        // 租金」抽剩「小巴」）。
        "港鐵退款", "九巴退款", "巴士退款", "小巴退款",
        "電車退款", "的士退款", "渡輪退款",
        "天星小輪退款", "高鐵退款", "車票退款",
        "船票退款", "全月通退款", "都會票退款",
        "交通退款", "港鐵退回", "巴士退回", "的士退回",
        "渡輪退回", "高鐵退回", "全月通退回",
        "港鐵工資", "巴士工資", "的士工資", "司機佣金",
        "的士租金", "小巴租金", "車隊租金",
        "交通津貼", "乘車津貼",
        "乘車費", "通勤費", "交通開支",
        "全月通", "都會票", "月票", "叮叮",
        // Round46：水電煤寬頻電話品牌／泛稱／退款簡
        // 寫，冇商戶標籤都抽到商戶，方向唔肯定嗰陣開
        // 支當支出、退款補貼當收入（預算／報價／未繳
        // 通知上面已先忽略）。長複合詞同位置揀較長嗰
        // 個，唔會抽走「電費退款」剩「電費」、「電費
        // 補貼」剩「電費」。唔加裸「電／電話」：電影
        // 電視訂閱、電話購物唔可以抽做水電商戶。
        "電費退款", "電費退回", "寬頻退款",
        "電話費退款", "電費補貼", "電費紓緩",
        "電費按金退回", "寬頻按金退回",
        "商舖水電費", "租客水電費",
        "中華電力", "香港電燈", "香港中華煤氣",
        "煤氣公司", "水務署", "網上行",
        "中國移動香港", "中國移動", "香港電訊",
        "有線寬頻", "和記電訊", "Hutchison Telecom", "3香港",
        "電費", "水費", "煤氣費", "水電費",
        "水電煤", "寬頻費", "寬頻月費", "寬頻",
        "上網費", "電話費", "固網電話費",
        "手提電話費", "流動電話費", "手機月費",
        "漫遊費", "數據費", "上台費", "電訊費",
        // Round47 compile sweep 修 Round46：退款退回回
        // 贈／補貼／商用複合詞簡寫要抽到成個商戶（以
        // 前「水費退款」抽剩「水費」、「電費回贈」抽剩
        // 「電費」）。品牌複合詞唔入：跟 Round46 預
        // 期，中電退款／中電員工薪金商戶抽品牌名。
        "水費退款", "水費退回", "煤氣費退款",
        "煤氣費退回", "電話費退回", "上網費退款",
        "電費回贈", "寬頻回贈", "水費回贈",
        "租客電費", "租客水費", "商舖電費",
        "寫字樓水電費", "公司水電費",
        "電訊公司人工", "寬頻公司人工",
        "水費補貼", "寬頻補貼", "電費津貼",
        "CSL", "CMHK", "Netvigator",
        // Round47：購物品零售品牌／商場／泛稱／退款簡
        // 寫，冇商戶標籤都抽到商戶，方向唔肯定嗰陣開
        // 支當支出、退款津貼當收入（預算／購物車／未
        // 付款訂單通知上面已先忽略）。長複合詞同位置
        // 揀較長嗰個，唔會抽走「購物退款」剩「購
        // 物」、「購物津貼」剩「購物」。唔加裸「銀
        // 包」：係付款方式唔係商戶。
        "購物退款", "購物退回", "網購退款",
        "退貨退款", "淘寶退款", "崇光退款",
        "購物津貼", "服飾津貼", "售貨員薪金",
        "店員薪金", "零售店租金", "商舖租金",
        // Round48 sweep：回贈／退回／補貼／收入複合
        // 詞簡寫要抽到成個商戶（以前「購物回贈」抽剩
        // 「購物」）。品牌工資唔入：跟 Round47 預期，
        // 崇光工資商戶抽品牌名。
        "購物回贈", "網購回贈", "買衫退回",
        "化妝品退回", "電器退回", "購物補貼",
        "售貨員收入", "店員收入",
        "崇光", "連卡佛", "永安百貨", "先施百貨",
        "裕華國貨", "千色店", "海港城", "太古廣場",
        "又一城", "朗豪坊", "時代廣場", "希慎廣場",
        "德福廣場", "奧海城", "新城市廣場",
        "屯門市廣場", "荃灣廣場", "青衣城",
        "東薈城", "旺角中心", "葵涌廣場", "波鞋街",
        "鴨寮街", "黃金商場", "高登電腦中心",
        "信和中心", "卓悅", "卡萊美", "中原電器",
        "電器幫", "三星", "索尼", "樂聲", "飛利浦",
        "戴森", "華為", "華碩", "宏碁", "聯想",
        "任天堂", "天貓", "京東", "閑魚",
        "佐丹奴", "班尼路", "堡獅龍", "鱷魚恤",
        "周大福", "六福珠寶", "周生生", "謝瑞麟",
        "景福珠寶", "金至尊", "卡地亞", "蒂芙尼",
        "勞力士", "歐米茄", "浪琴", "香奈兒",
        "迪奧", "古馳", "愛馬仕", "普拉達",
        "巴寶莉", "蔻馳", "瓏驤", "思琳", "羅意威",
        "巴黎世家", "聖羅蘭", "紀梵希", "華倫天奴",
        "范思哲", "阿瑪尼",
        "SOGO", "Lane Crawford", "Citistore",
        "Colourmix", "Harbour City", "Pacific Place",
        "Festival Walk", "Langham Place",
        "Times Square", "Hysan Place",
        "Telford Plaza", "Olympian City",
        "New Town Plaza", "Citygate Outlets",
        "Samsung", "Sony", "Panasonic", "Philips",
        "Dyson", "Bose", "Huawei", "Asus", "Acer",
        "Lenovo", "Nintendo", "Tmall", "JD.com",
        "eBay", "SHEIN", "ASOS", "iHerb",
        "Farfetch", "SSENSE", "StockX", "H&M",
        "Bershka", "Giordano", "Bossini", "G2000",
        "Nike", "Adidas", "New Balance", "Puma",
        "Skechers", "FILA", "Converse",
        "Timberland", "Clarks", "ECCO", "ALDO",
        "Pedro", "Michael Kors", "Kate Spade",
        "Tory Burch", "Longchamp", "Furla", "Bally",
        "Celine", "Loewe", "Balenciaga", "Givenchy",
        "Valentino", "Versace", "Armani", "Lacoste",
        "Calvin Klein", "Hollister", "Superdry",
        "Ted Baker", "Moncler", "Patagonia",
        "Salomon", "Hoka", "Asics", "Mizuno",
        "Saucony", "Cartier", "Tiffany", "Rolex",
        "Omega", "Longines", "IWC", "Panerai",
        "Chanel", "Dior", "Gucci", "Hermes",
        "Prada", "Burberry", "Ferragamo",
        "Saint Laurent", "Bottega Veneta",
        "Louis Vuitton", "Ralph Lauren",
        "Tommy Hilfiger", "Hugo Boss",
        "Vivienne Westwood", "Alexander McQueen",
        "Decathlon",
        "購物", "網購", "買嘢", "訂貨", "集運",
        "手信", "花束", "鮮花", "花店", "百貨公司",
        "家電", "電子產品", "手提電腦", "平板電腦",
        "智能手錶", "遊戲機", "雪櫃", "洗衣機",
        "冷氣機", "電視機", "焗爐", "微波爐",
        "電飯煲", "風筒", "吸塵機", "除濕機",
        "梳化", "床褥", "衣櫃", "書枱", "餐枱",
        "地氈", "床單", "枕頭", "毛巾", "收納箱",
        "服飾", "買衫", "買鞋", "衫褲鞋襪", "衣物", "衣服",
        "外套", "牛仔褲", "連身裙", "波鞋", "皮鞋",
        "高踭鞋", "手袋", "背囊", "化妝品",
        "護膚品", "香水", "口紅", "粉底", "面膜",
        "防曬", "美容院", "理髮店", "髮型屋",
        "美甲店", "退貨費", "退貨",
        // Round48：戲院售票場館主題公園 KTV 機舖
        // 課金／退款簡寫，冇商戶標籤都抽到商戶，方
        // 向唔肯定嗰陣開支當支出、退款中獎當收入
        // （預算／免費門票／未付款通知上面已先忽
        // 略）。長複合詞同位置揀較長嗰個，唔會抽走
        // 「戲院退款」剩「戲院」、「娛樂津貼」剩
        // 「娛樂」。唔加裸「票／遊戲」：車票交通、
        // 遊戲機購物唔可以抽做娛樂商戶。
        "戲院退款", "戲飛退款", "演唱會退款",
        "主題公園退款", "迪士尼退款",
        "海洋公園退款", "課金退款", "娛樂退款",
        "娛樂津貼", "售票員薪金", "戲院租金",
        // Round49 sweep：回贈／退回／補貼／收入複
        // 合詞簡寫要抽到成個商戶（以前「娛樂回贈」
        // 抽剩「娛樂」）。品牌工資唔入：跟 Round48
        // 預期，英皇戲院工資商戶抽品牌名。
        "娛樂回贈", "戲飛回贈", "演唱會回贈",
        "門票退回", "戲飛退回", "戲院退回",
        "演唱會退回", "課金退回", "周邊退款",
        "周邊退回", "紀念品退款", "娛樂補貼",
        "售票員收入", "演員收入",
        "戲院人工", "六合彩中獎", "中獎獎金",
        "百老匯院線", "嘉禾院線", "英皇戲院",
        "MCL戲院", "影藝戲院", "高先電影院",
        "城市售票網", "快達票", "URBTIX",
        "香港體育館", "紅館", "亞博館",
        "啟德體育園", "戲曲中心", "西九文化區",
        "香港文化中心", "香港迪士尼樂園",
        "迪士尼樂園", "海洋公園", "主題公園",
        "水上樂園", "Neway", "Red MR",
        "卡拉OK", "唱K", "機舖", "遊戲中心",
        "Steam", "PlayStation", "香港賽馬會",
        "六合彩", "香港故宮文化博物館",
        "香港藝術館", "香港科學館",
        "娛樂開支", "戲飛", "電影票", "睇戲",
        "演唱會門票", "演唱會", "音樂會",
        "音樂劇", "話劇", "舞台劇", "歌劇",
        "劇院", "入場費", "樂園年票",
        "手遊課金", "遊戲課金", "課金",
        "打麻雀", "麻雀館", "卡丁車", "摩天輪",
        "展覽門票", "博物館門票", "動漫節",
        "投注", "賽馬", "足球博彩",
        "Netflix", "Disney+", "Now TV",
        "myTVSUPER", "串流訂閱",
        "演唱會周邊", "紀念品", "娛樂",
        // Round49：美容品牌／剪髮染髮美甲脫毛醫美
        // ／退款簡寫，冇商戶標籤都抽到商戶，方向唔
        // 肯定嗰陣開支當支出、退款津貼當收入（預算
        // ／免費 facial／未付款套票通知上面已先忽
        // 略）。長複合詞同位置揀較長嗰個，唔會抽走
        // 「美容退款」剩「美容」、「美容津貼」剩
        // 「美容」。唔加裸「按摩」：曼谷按摩既有規
        // 格歸其他。
        "美容退款", "剪髮退款", "facial退款",
        "美容療程退款", "脫毛退款", "美甲退款",
        "美容回贈", "美容退回", "剪髮退回",
        // Round50 sweep：回贈／退回／補貼／工資複
        // 合詞簡寫要抽到成個商戶（以前「剪髮回贈」
        // 抽剩「剪髮」）。品牌工資唔入：跟 Round49
        // 預期，資生堂工資商戶抽品牌名。
        "剪髮回贈", "facial回贈", "美甲回贈",
        "脫毛回贈", "香水回贈", "Sephora回贈",
        "Sephora退回", "資生堂回贈", "資生堂退回",
        "美容院退款", "髮廊退款", "醫美退款",
        "美容補貼", "美甲師工資", "理髮師工資",
        "美容津貼", "美容師薪金", "髮型師薪金",
        "化妝師薪金", "美容院租金", "髮廊租金",
        "美容院人工", "Sephora", "資生堂",
        "Shiseido", "SK-II", "雅詩蘭黛",
        "Estee Lauder", "蘭蔻", "Lancome",
        "植村秀", "歐萊雅", "妮維雅", "Nivea",
        "玉蘭油", "Olay", "曼秀雷敦", "Innisfree",
        "Laneige", "雪花秀", "契爾氏", "Kiehl's",
        "嬌韻詩", "Clarins", "倩碧", "Clinique",
        "悅木之源", "NARS", "Bobbi Brown",
        "3CE", "Canmake", "美容開支", "美容療程",
        "美容套票", "預付套票", "facial",
        "面部護理", "剪髮", "洗剪吹", "染髮",
        "電髮", "焗油", "美甲", "修甲", "gel甲",
        "種睫毛", "美睫", "紋眉", "霧眉",
        "脫毛", "激光脫毛", "纖體", "醫美",
        "醫學美容", "微整形", "肉毒桿菌",
        "皮秒激光", "水光針", "植髮", "紋身",
        "穿耳", "精華液", "精華", "卸妝水",
        "潔面乳", "美容",
        // Round50：醫療機構／睇醫生診金藥費牙醫中
        // 醫體檢疫苗／退款簡寫，冇商戶標籤都抽到商
        // 戶，方向唔肯定嗰陣開支當支出、退款津貼當
        // 收入（預算／免費體檢／未付款診金通知上面
        // 已先忽略）。長複合詞同位置揀較長嗰個，唔
        // 會抽走「醫療退款」剩「醫療」、「醫療津
        // 貼」剩「醫療」。唔加裸「眼鏡／按摩」：太
        // 陽眼鏡其他、曼谷按摩其他既有規格。
        "醫療退款", "診金退款", "藥費退款",
        "住院退款", "手術退款", "牙科退款",
        "中醫退款", "體檢退款", "醫療回贈",
        "醫療退回", "診金退回", "醫療津貼",
        // Round51 sweep：回贈／退回／補貼／醫護工
        // 資複合詞簡寫要抽到成個商戶（以前「診金
        // 回贈」抽剩「診金」）；品牌工資唔入：跟美
        // 容預期，養和工資商戶抽品牌名。裸品牌名
        // 以前冇入表，「卓健 HKD 450」抽唔到商戶
        // 跌做未知商戶（Round50 測試預期卓健）。
        "睇醫生回贈", "診金回贈", "藥費回贈",
        "補牙回贈", "牙醫回贈", "中醫回贈",
        "體檢回贈", "疫苗回贈", "養和回贈",
        "養和退回", "卓健回贈", "卓健退款",
        "卓健退回", "醫療補貼", "護士工資",
        "牙醫工資", "養和", "仁安", "聖保祿",
        "港怡", "卓健", "醫思", "盈健", "尚至",
        "仁健", "余仁生", "位元堂", "華潤堂",
        "龍豐",
        "醫生薪金", "護士薪金", "診所租金",
        "藥房租金", "診所人工", "養和醫院",
        "仁安醫院", "浸會醫院", "聖保祿醫院",
        "聖德肋撒醫院", "港怡醫院", "中大醫院",
        "威爾斯親王醫院", "瑪麗醫院",
        "伊利沙伯醫院", "屯門醫院", "將軍澳醫院",
        "廣華醫院", "東區醫院", "律敦治醫院",
        "博愛醫院", "仁濟醫院", "明愛醫院",
        "東華醫院", "卓健醫療", "醫思醫療",
        "康健醫療", "盈健醫療", "尚至醫療",
        "仁健醫學", "柏立基", "希瑪眼科",
        "眼鏡88", "醫療開支", "醫療費",
        "睇醫生", "看醫生", "診症", "診金",
        "門診費", "門診", "覆診", "急症室",
        "住院費", "住院", "手術費", "手術",
        "藥費", "配藥", "處方藥", "診所",
        "醫院", "藥房", "普通科", "專科醫生",
        "家庭醫生", "牙醫", "牙科", "補牙",
        "剝牙", "洗牙", "箍牙", "植牙",
        "杜牙根", "智慧齒", "中醫", "針灸",
        "推拿", "正骨", "脊醫", "拔罐", "刮痧",
        "艾灸", "跌打", "物理治療", "職業治療",
        "言語治療", "心理治療", "心理輔導",
        "精神科", "眼科", "皮膚科", "婦科",
        "兒科", "耳鼻喉科", "骨科", "心臟科",
        "驗身", "身體檢查", "健康檢查", "體檢",
        "驗血", "抽血", "化驗", "x光",
        "磁力共振", "超聲波", "心電圖", "大腸鏡",
        "胃鏡", "驗眼", "配眼鏡", "隱形眼鏡",
        "激光矯視", "助聽器", "輪椅", "疫苗",
        "流感針", "打針", "感冒藥", "退燒藥",
        "止痛藥", "抗生素", "眼藥水", "藥膏",
        "活絡油", "維他命", "保健品", "營養師",
        "救護車費", "救護車", "醫療券", "醫療",
        // Round51：寵物品牌／毛孩貓糧獸醫寵物美容
        // 寄宿／退款簡寫，冇商戶標籤都抽到商戶，方
        // 向唔肯定嗰陣開支當支出、退款津貼當收入
        // （預算／免費寵物美容／未付款貓糧通知上面
        // 已先忽略）。長複合詞同位置揀較長嗰個，唔
        // 會抽走「寵物退款」剩「寵物」、「寵物津
        // 貼」剩「寵物」。唔加裸「晶片／項圈／蛋
        // 糕」：電子／時裝／餐飲既有規格。
        "寵物退款", "貓糧退款", "狗糧退款",
        "獸醫退款", "寵物美容退款", "寵物回贈",
        "寵物退回", "貓糧回贈", "貓糧退回",
        "獸醫回贈", "寵物店退款", "小佩退款",
        "寵物津貼", "獸醫薪金", "寵物美容師工資",
        "寵物補貼", "寵物店租金", "獸醫診所租金",
        "寵物店人工", "Q-PETS", "Whiskers N Paws",
        "寵物國度", "寵物城", "PetsOrder",
        "愛護動物協會", "SPCA", "城大動物醫療中心",
        "Creature Comforts", "Pets Central",
        "Royal Canin", "Orijen", "Whiskas",
        "Pedigree", "偉嘉", "漁護署",
        "寵物開支", "毛孩開支", "毛孩",
        "貓主子", "主子開支", "貓咪開支",
        "狗狗開支", "獸醫診所", "獸醫",
        "動物醫院", "動物診所", "貓醫院",
        "寵物醫療", "寵物疫苗", "貓疫苗",
        "狗疫苗", "寵物絕育", "絕育", "狗牌",
        "寵物牌照", "寵物美容店", "寵物美容",
        "寵物沖涼", "貓沖涼", "狗沖涼", "剪毛",
        "寵物寄宿", "寵物寄養", "寵物酒店",
        "寵物託管", "寵物保姆", "放狗",
        "寵物訓練", "寵物的士", "寵物接送",
        "寵物托運", "寵物店", "寵物糧",
        "寵物食品", "寵物用品", "寵物零食",
        "寵物玩具", "寵物推車", "寵物攝影",
        "寵物蛋糕", "寵物展", "貓糧訂購",
        "貓糧", "狗糧", "魚糧", "倉鼠",
        "貓砂盆", "貓砂", "貓樹", "貓爬架",
        "貓罐頭", "貓條", "牽繩", "狗帶",
        "智能貓砂機", "自動餵食器", "小佩",
        "Petkit", "水族", "魚缸", "寵物驅蟲",
        "跳蚤", "心絲蟲", "杜蟲", "寵物領養",
        "領養費", "買貓", "買狗", "寵物火化",
        "寵物善終", "貓咪", "狗狗", "寵物",
        // Round52 sweep：品牌工資／回贈退回複合詞
        // 簡寫，冇商戶標籤都抽到商戶，唔跌做未知商
        // 戶（跟 Round51 醫療 sweep 一致）。品牌工
        // 資抽品牌名，方向收入分類薪金。
        "寵物國度工資", "寵物國度收入",
        "愛護動物協會工資", "SPCA工資",
        "毛孩回贈", "毛孩退回", "絕育退款",
        "絕育回贈", "狗牌退款", "貓砂回贈",
        "小佩退回", "寵物寄宿回贈",
        // Round52 sweep 補：狗糧小佩回贈同獸醫角
        // 色工資簡寫抽成個商戶，唔抽剩裸名。
        "狗糧回贈", "狗糧退回", "小佩回贈",
        "寵物美容回贈", "獸醫退回",
        "寵物國度退款", "寵物國度回贈",
        "獸醫工資", "獸醫收入", "獸醫佣金",
        "寵物美容師薪金", "寵物美容師收入",
        "寵物美容師佣金", "寵物保姆收入",
        "放狗工資",
        // Round52：社交開支／收利是退款簡寫，冇商
        // 戶標籤都抽到商戶，方向唔肯定嗰陣開支當支
        // 出、收利是津貼當收入（預算／免費派對／未
        // 付款聚餐通知上面已先忽略）。長複合詞同位
        // 置揀較長嗰個，唔會抽走「收利是」剩「利
        // 是」、「社交津貼」剩「社交」。唔加裸「禮
        // 物／蛋糕／花」：購物餐飲既有規格。
        "收到利是", "收利是", "利是收入",
        "逗利是", "收到紅包", "收紅包",
        "紅包收入", "收到賀禮", "賀禮收入",
        "聚會退款", "聚餐退款", "派對退款",
        "派對退回", "聚會退回", "送禮退款",
        "利是退回", "團年飯退款",
        "社交津貼", "開工利是", "社交補貼",
        "活動統籌薪金", "派對公司工資",
        // Round53 sweep：回贈退回／統籌司儀工資複
        // 合詞簡寫抽成個商戶，唔抽剩裸利是派對。
        "利是回贈", "紅包回贈", "聚會回贈",
        "聚餐回贈", "派對回贈", "送禮回贈",
        "生日禮物退款", "生日禮物回贈",
        "團年飯回贈", "夾錢退款",
        "社交工資", "派對公司獎金",
        "派對統籌工資", "活動司儀工資",
        "派對場地租金", "聚會場地租金",
        "派對公司租金", "派對公司人工",
        "社交開支", "社交支出", "社交費",
        "社交活動", "派利是", "利是錢",
        "派紅包", "人情費", "飲喜酒", "喜酒",
        "朋友聚會", "同事聚餐", "同學聚會",
        "家庭聚會", "聚會費", "聚會",
        "聚餐費", "聚餐", "朋友飯局", "飯局",
        "生日派對", "聖誕派對", "新年派對",
        "派對費", "派對", "生日會", "慶生",
        "歡送會", "迎新會", "慶功宴",
        "慶功酒", "散水宴", "團年飯",
        "開年飯", "團年宴", "開年宴", "春茗",
        "公司晚宴", "週年晚宴", "周年晚宴",
        "送禮費", "送禮", "生日禮物",
        "聖誕禮物", "交換禮物", "情人節禮物",
        "母親節禮物", "父親節禮物",
        "拜年賀禮", "賀年禮盒", "送月餅",
        "月餅禮盒", "探病慰問", "慰問金",
        "慰問禮物", "送花", "夾錢食飯",
        "夾錢", "AA制", "夾份", "請客",
        "請食飯", "做東", "同學會費",
        "同學會", "社團會費", "工會會費",
        "宗親會費", "賀禮", "紅包", "利是",
        "社交",
        // Round61：節日／利是複合詞簡寫抽成個商戶
        // （長複合詞贏裸利是／月餅／糭）。
        "節日禮物退款", "交換禮物退款",
        "生日飯退款", "中秋禮盒退款",
        "賀年禮盒退款", "聖誕禮物退回",
        "節日禮物", "節日禮盒", "節日送禮",
        "節日開支", "節日支出", "中秋禮盒",
        "中秋送禮", "端午禮盒", "端午送禮",
        "新年禮盒", "賀年禮品", "賀年送禮",
        "拜年禮物", "送糭", "送粽", "糭禮盒",
        "粽禮盒",
        "聖誕送禮", "利是封", "利是支出",
        "派利是錢", "生日飯", "冬至飯",
        "中秋飯", "做冬", "花紅利是",
        "利是花紅", "收工利是", "公司利是",
        "老闆利是", "僱主利是", "開工紅包",
        "花紅紅包", "利是錢收入",
        "月餅退款", "糭退款", "年糕退款",
        "湯圓退款", "聖誕大餐退款",
        "生日蛋糕退款", "聖誕大餐",
        "聖誕自助餐", "除夕大餐", "節日大餐",
        "情人節大餐", "母親節大餐",
        "父親節大餐", "中秋大餐", "生日蛋糕",
        "月餅", "鹹肉糭", "豆沙糭", "糭", "粽",
        "年糕", "湯圓", "辦年貨", "年貨退款",
        "賀年食品退款", "賀年食品", "年貨",
        // Round54 sweep：教育回贈／工資佣金獎金複
        // 合詞簡寫抽成個商戶，唔抽剩裸網課教材。
        "網課回贈", "教材回贈", "講座回贈",
        "研討會回贈", "進修回贈", "學費回贈",
        "教育工資", "教育佣金", "教育獎金",
        "培訓工資", "培訓佣金", "培訓獎金",
        "講師佣金", "講師獎金", "教師工資",
        "教師佣金", "教師獎金",
        "培訓機構佣金", "培訓機構獎金",
        "補習中心收入", "課程佣金", "課程獎金",
        // Round53：教育開支／網課培訓進修教材講座
        // 退款簡寫，冇商戶標籤都抽到商戶，方向唔肯
        // 定嗰陣開支當支出、退款津貼當收入（預算／
        // 免費課程／未付款課程通知上面已先忽略）。
        // 長複合詞同位置揀較長嗰個，唔會抽走「課程
        // 退款」剩「課程費」、「教育津貼」剩「教育
        // 開支」。唔加裸「課程／培訓／書／班」：工
        // 作坊娛樂、購物、交通既有規格。
        "課程退款", "課程退回", "培訓退款",
        "教育退款", "進修退款", "網課退款",
        "教材退款", "講座退款", "研討會退款",
        "教育津貼", "培訓津貼", "進修津貼",
        "教育補貼", "培訓資助", "講師收入",
        "培訓中心租金", "教育中心租金",
        "補習中心租金", "企業培訓費",
        "員工培訓費", "課程登記", "培訓報名",
        "講座報名", "教育開支", "教育支出",
        "教育費用", "教育費", "進修開支",
        "進修費", "培訓開支", "培訓費",
        "課程開支", "課程費用", "課程費",
        "學習開支", "學習費", "讀書費",
        "網課", "網上課程", "線上課程",
        "遙距課程", "錄播課程", "直播課程",
        "一對一課程", "小組課程", "學習平台",
        "Udemy", "Coursera", "Skillshare",
        "MasterClass", "Duolingo",
        "語言課程", "語言班", "語言中心",
        "語言學校", "英文課程", "日文課程",
        "日文班", "韓文課程", "韓文班",
        "普通話課程", "廣東話班", "法文班",
        "德文班", "西班牙文班",
        "專業課程", "專業考試", "證書課程",
        "文憑課程", "學位課程", "碩士課程",
        "博士課程", "大學課程", "成人教育",
        "職業培訓", "技能培訓", "在職培訓",
        "編程課程", "會計課程", "碩士學費",
        "博士學費", "持續進修課程", "進修課程",
        "培訓課程", "教育課程", "興趣班",
        "謝師宴", "講座費", "講座",
        "研討會費", "研討會", "教材費", "教材",
        "書籍費", "參考書", "練習冊", "題庫",
        "模擬試卷", "學習用品", "圖書證",
        "借書證", "考牌費", "專業資格考試",
        "會計師考試", "HKICPA", "ACCA",
        "地產代理考試", "保險中介人考試",
        "證券考試", "導遊考試", "救生員考試",
        "急救證書", "急救課程", "安全主任課程",
        "公開考試", "升學顧問費", "升學顧問",
        "留學顧問費", "留學顧問", "留學申請費",
        "海外升學", "暑期交流", "導師費",
        "私人導師", "培訓機構", "培訓中心",
        "教育機構", "教育中心", "學習中心",
        "補習中心", "補習社", "進修學院",
        "專業進修學校", "HKU SPACE",
        "職業訓練局", "VTC", "僱員再培訓",
        "再培訓課程", "港大", "中大", "科大",
        "理大", "城大", "浸大", "嶺大", "教大",
        "都會大學", "樹仁大學", "恒生大學",
        "珠海學院", "明愛專上學院",
        // Round54：旅行開支／機票酒店旅行團退款簡
        // 寫，冇商戶標籤都抽到商戶，方向唔肯定嗰陣
        // 開支當支出、退款津貼當收入（預算／免費旅
        // 行／未付款酒店通知上面已先忽略）。長複合
        // 詞同位置揀較長嗰個，唔會抽走「機票退款」
        // 剩「機票」、「旅遊津貼」剩「旅遊費」。唔
        // 加裸「旅行／旅遊／飛」：學校旅行教育、蜜
        // 月社交、旅遊保險家居既有規格。
        "機票退款", "機票退回", "機票回贈",
        "酒店退款", "酒店退回", "酒店回贈",
        "旅行團退款", "旅遊退款", "旅行退款",
        "住宿退款", "訂房退款", "郵輪退款",
        "旅遊津貼", "旅行津貼", "出差津貼",
        "差旅津貼", "導遊收入", "導遊工資",
        "領隊工資", "旅行社工資",
        "旅行社租金", "酒店租金", "出差費",
        "差旅費", "旅行團報名", "酒店預訂",
        "機票預訂", "旅行開支", "旅行支出",
        "旅行費用", "旅行費", "旅遊開支",
        "旅遊支出", "旅遊費用", "旅遊費",
        "旅費", "去旅行", "旅行團費", "旅行團",
        "自由行", "機加酒", "旅遊套票",
        "酒店費", "酒店住宿", "酒店訂房", "酒店",
        "住宿費", "住宿", "訂房費", "訂房",
        "民宿費", "民宿", "青年旅舍", "度假村",
        "Airbnb", "Agoda", "Booking.com",
        "Expedia", "Trip.com", "Hotels.com",
        "Traveloka", "Klook", "KKday",
        "旅行社", "永安旅遊", "康泰旅行社",
        "美麗華旅遊", "縱橫遊", "東瀛遊",
        "新華旅遊", "中國旅行社", "中旅社",
        "導遊費", "領隊費", "景點門票",
        "旅遊景點", "郵輪費", "郵輪",
        "機票費", "來回機票", "單程機票", "機票",
        "航班費", "機場稅", "燃油附加費",
        "行李費", "託運行李", "選座費",
        "航空公司", "國泰航空", "國泰",
        "Cathay Pacific", "香港快運", "HK Express",
        "大灣區航空", "長榮航空", "中華航空",
        "全日空", "日本航空", "韓亞航空",
        "大韓航空", "新加坡航空", "酷航",
        "亞洲航空", "AirAsia", "樂桃航空",
        "捷星", "Jetstar", "高鐵票", "高鐵車票",
        "港澳船票", "船票", "噴射飛航",
        "金光飛航", "機場巴士", "機場接送",
        "租車費", "自駕租車",
        // Round55 sweep：旅行回贈退回／工資佣金
        // 獎金複合詞簡寫抽成個商戶，唔抽剩裸機票
        // 酒店旅行團。
        "航班回贈", "航空公司回贈",
        "國泰回贈", "高鐵票回贈",
        "船票回贈", "租車回贈",
        "旅行團回贈", "住宿回贈",
        "訂房回贈", "民宿回贈",
        "郵輪回贈", "景點門票回贈",
        "導遊費回贈", "自由行回贈",
        "機加酒回贈", "Klook回贈",
        "KKday回贈", "Agoda回贈",
        "旅行工資", "旅行佣金",
        "旅行獎金", "旅遊工資",
        "旅遊佣金", "旅遊獎金",
        "酒店佣金", "航空公司佣金",
        "航空公司獎金", "國泰工資",
        "國泰佣金", "旅行社獎金",
        "旅遊公司佣金", "領隊獎金",
        "機師佣金", "郵輪工資",
        "Klook工資", "Klook佣金",
        "Agoda工資", "旅行收入",
        "旅遊收入",
        // Round55：訂閱費／自動續訂／影視音樂雲端
        // 軟件 AI 遊戲報紙雜誌退款簡寫，冇商戶標籤
        // 都抽到商戶，方向唔肯定嗰陣開支當支出、退
        // 款津貼當收入（預算／免費試用／即將續訂通
        // 知上面已先忽略）。長複合詞同位置揀較長嗰
        // 個，唔會抽走「訂閱退款」剩「訂閱」、「訂
        // 閱津貼」剩「訂閱費」。唔加裸「月費／年費
        // ／會員費」：健身寬頻超市龕位既有規格。
        "訂閱退款", "訂閱退回", "訂閱回贈",
        "訂閱費退款", "自動續訂退款", "續訂退款",
        "取消訂閱退款", "串流訂閱退款",
        "Netflix退款", "Spotify退款",
        "Disney+退款", "iCloud退款",
        "訂閱津貼", "訂閱補貼", "訂閱收入",
        "頻道訂閱收入", "Netflix工資",
        "訂閱平台租金", "串流平台租金",
        "訂閱登記", "訂閱申請",
        "訂閱開支", "訂閱支出", "訂閱費用",
        "訂閱費", "訂閱服務", "訂閱計劃",
        "月費訂閱", "年費訂閱", "會員訂閱",
        "會員月費", "會員年費", "自動續訂",
        "續訂費", "月費計劃",
        "影視訂閱", "串流訂閱", "音樂訂閱",
        "電視訂閱", "有線電視", "寬頻電視",
        "軟件訂閱", "雲端訂閱", "雲端儲存",
        "遊戲訂閱", "遊戲會員", "報紙訂閱",
        "雜誌訂閱", "電子書訂閱",
        "Netflix", "Disney+", "HBO Max",
        "Now TV", "myTVSUPER", "Viu Premium",
        "Apple TV+", "Prime Video",
        "Amazon Prime", "YouTube Premium",
        "YouTube Music", "愛奇藝", "騰訊視頻",
        "Spotify", "Apple Music", "KKBOX",
        "JOOX", "iCloud+", "iCloud",
        "Google One", "Dropbox", "OneDrive",
        "Microsoft 365", "Adobe", "Canva",
        "Figma", "Notion", "ChatGPT", "OpenAI",
        "Claude Pro", "Google AI Pro",
        "NordVPN", "1Password",
        "PS Plus", "PlayStation Plus",
        "Xbox Game Pass", "Game Pass",
        "Nintendo Switch Online",
        "明報訂閱", "經濟日報訂閱",
        "Kindle Unlimited", "Audible",
        "Patreon", "Twitch訂閱", "訂閱",
        // Round56：租金交租公屋劏房／租金退款收租津
        // 貼簡寫，冇商戶標籤都抽到商戶，方向唔肯定嗰
        // 陣開支當支出、退款收租津貼當收入（預算／欠
        // 租／加租通知上面已先忽略）。長複合詞同位置
        // 揀較長嗰個，唔會抽走「租金退款」剩「租
        // 金」、「租金津貼」剩「租金」、「租金按金」
        // 剩「租金」。唔加裸「租」：租車場地租用學生
        // 宿舍各跟原本規格。
        "租金退款", "租金退回", "租金回贈",
        "房租退款", "收租", "租金收入",
        "租客租金", "出租收入", "物業出租收入",
        "租金津貼", "租金補貼", "房屋津貼",
        "寫字樓租金", "辦公室租金", "商用租金",
        "舖位租金", "工廈租金", "公屋租金",
        "劏房租金", "套房租金", "唐樓租金",
        "村屋租金", "合租租金", "分租租金",
        "租金連管理費", "租屋登記",
        "租金開支", "租金支出", "租金費用",
        "住宅租金", "每月租金", "預繳租金",
        "續租費", "交租", "房租", "月租",
        "租屋", "租樓", "租金",
        // Round57：薪金出糧花紅日薪職津／人工成本招
        // 聘費簡寫，冇商戶標籤都抽到商戶，方向唔肯定
        // 嗰陣收入當收入、人工成本當支出（預算／加薪
        // 通知上面已先忽略）。長複合詞同位置揀較長嗰
        // 個，唔會抽走「薪金收入」剩「薪金」、「人工
        // 成本」剩「人工」。唔加裸「人工／糧」：外傭
        // 人工兼職人工糧單各跟原本規格。
        "薪金收入", "工資收入", "花紅收入",
        "人工成本", "薪金支出", "工資支出",
        "人工支出", "員工人工", "外判人工",
        "招聘費", "獵頭費",
        "在職家庭津貼", "傷殘津貼",
        "離職補償", "工傷補償",
        "年假薪酬", "假期薪酬",
        "勤工獎", "全勤獎", "表現花紅",
        "績效獎金", "基本薪金",
        "日薪", "時薪", "週薪", "三糧",
        "職津", "ot費",
        "薪金", "工資", "出糧", "月薪",
        "花紅", "雙糧", "獎金", "佣金",
        "底薪", "薪酬", "加班費",
        "遣散費", "長期服務金", "代通知金",
        "預支薪金",
        // Round58：信用卡年費回贈預借現金還款簡寫，
        // 冇商戶標籤都抽到商戶。長複合詞同位置揀較
        // 長嗰個，唔會抽走「積分兌換現金回贈」剩
        // 「現金回贈」、「信用卡年費」剩「年費」。
        "積分兌換現金回贈", "積分兌換禮券",
        "信用卡年費", "信用卡利息", "信用卡回贈",
        "信用卡自動還款", "自動還款", "全數找數",
        "現金回贈", "簽賬回贈", "簽帳回贈",
        "預借現金", "現金透支", "年費退回",
        "簽帳消費",
        "碌卡消費", "刷卡消費", "信用卡消費",
        "簽帳", "碌卡", "刷卡",
        // Round59：銀行收費FPS入票利息回贈簡寫，冇
        // 商戶標籤都抽到商戶。長複合詞同位置揀較長
        // 嗰個，唔會抽走「支票存入」剩「支票」、「轉
        // 數快轉帳」剩「轉數快」。唔加裸「利息／回贈
        // ／月費」：信用卡按揭利息、超市回贈、健身月
        // 費各跟原本規格。
        "外幣兌換差價", "跨行提款費", "電匯手續費",
        "低結餘費", "支票簿費", "退票費",
        "戶口月費", "帳戶月費", "銀行收費",
        "銀行手續費", "戶口管理費",
        "轉數快轉帳", "轉數快轉賬",
        "入票",
        "活期利息", "定期存款利息", "定期利息",
        "存款利息", "利息收入",
        "銀行回贈", "開戶獎賞", "迎新獎賞",
        // Round60：電子錢包增值提現朋友轉帳／消費券回
        // 贈簡寫，冇商戶標籤都抽到商戶。長複合詞揀較長
        // 嗰個。唔加裸品牌：錢包付款消費照跟零售商戶。
        "政府電子消費券", "電子消費券", "消費券",
        "AlipayHK增值", "支付寶增值", "PayMe增值",
        "WeChat Pay增值", "微信支付充值", "微信支付增值",
        "電子錢包增值", "錢包增值", "電子錢包充值",
        "AlipayHK提現", "PayMe提現", "電子錢包提現",
        "錢包提現", "提現至銀行",
        "PayMe轉帳俾朋友", "AlipayHK轉帳俾朋友",
        "錢包轉帳俾朋友", "電子錢包轉帳",
        "電子錢包回贈", "錢包回贈", "回贈入錢包",
        "積分入錢包", "AlipayHK回贈", "PayMe回贈",
        // Round61 sweep：增值回贈／增值提現手續費簡
        // 寫商戶，長複合詞揀較長嗰個。
        "AlipayHK增值回贈", "錢包增值回贈", "增值回贈",
        "PayMe增值手續費", "電子錢包提現手續費",
        "增值手續費", "提現手續費",
        // Round66：新錢包增值提現轉帳回贈＋AlipayHK
        // 兌現簡寫，冇商戶標籤都抽到商戶；生命週期沖正
        // 拒付部分退款簡寫同理。唔加裸品牌／裸兌現：
        // 錢包付款消費照跟零售商戶、支票兌現照跟入賬。
        "Tap&Go增值", "拍住賞增值", "BoC Pay增值",
        "PayPal增值", "八達通銀包增值",
        "Tap&Go提現", "拍住賞提現", "BoC Pay提現",
        "PayPal提現", "AlipayHK兌現", "支付寶兌現",
        "Tap&Go轉帳俾朋友", "BoC Pay轉帳俾朋友",
        "PayPal轉帳俾朋友", "八達通銀包轉帳",
        "Tap&Go回贈", "拍住賞回贈", "BoC Pay回贈",
        "PayPal回贈", "八達通銀包回贈",
        "交易沖正", "沖正入賬", "拒付入賬", "部分退款",
        // CI355 Round64：街坊維修小服務簡寫冇商戶標
        // 籤都抽到商戶（以前分類認得但抽取跌未知商
        // 戶）；退款複合詞同位置揀較長，商戶跟返規格
        // 保留「瑜伽退款／買衫退款」等全名。
        "修鞋", "補鞋", "鞋匠", "改衫", "改褲",
        "車褲腳", "車邊", "改衣", "裁縫", "修補衣服",
        "修錶", "換錶帶", "換錶電池", "手機維修",
        "爆mon", "換mon", "電腦維修", "平板維修",
        "曬相", "沖曬", "證件相", "過膠",
        "電器維修", "雪櫃維修", "清潔公司",
        "地氈清洗", "窗簾清洗",
        "瑜伽退款", "買衫退款", "化妝品退款",
        "送糭退款", "送粽退款"
    ]
}
