import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - v4.1.11 從其他 App 匯入（Ching CSV）
// 網頁版 v4.1.11 已驗證行為嘅 app 版：揀檔 → 預覽 → 唔啱分類逐個問
// （加做新分類／對應去現有分類）→ 確認先入。飲食自動對餐飲唔使問。
// 外幣存原幣金額 + 原檔港幣金額（hkdMinor），總數用港幣，一仙不差。
// 轉賬入做轉賬型，唔計支出。重複（同一檔再入）全部跳過。

struct ChingCSVRow: Identifiable {
    var id: Int
    var date: Date
    var direction: TransactionDirection
    var amountMinor: Int
    var currencyCode: String
    var hkdMinor: Int
    var categoryName: String
    var accountName: String
    var destinationAccount: String
    var merchant: String
    var note: String
    var fingerprint: String
    /// Round8 以前用成行原文計嘅舊指紋；已匯入交易存嘅係呢個，
    /// 去重嗰陣新舊一齊查，升級後再入舊檔唔會重複。
    var legacyFingerprint: String = ""
}

struct ChingCSVPreview {
    var rows: [ChingCSVRow]
    var freshRows: [ChingCSVRow]
    var duplicateCount: Int
    var expenseCount: Int
    var incomeCount: Int
    var transferCount: Int
    var fromDate: Date?
    var toDate: Date?
    var accounts: [String]
    var newAccounts: [String]
    /// Meowneys 冇嘅分類（名稱 → 筆數），要逐個問用戶。
    var unmatchedCategories: [(name: String, count: Int)]
}

enum ChingCSVImporter {
    /// 自動對應，唔使問用戶。
    static let autoMap: [String: String] = [
        "飲食": "餐飲",
        // Round15：薪金同義分類自動對應，唔使逐個問。
        "工資": "薪金", "工资": "薪金", "月薪": "薪金", "薪酬": "薪金",
        "花紅": "薪金", "雙糧": "薪金", "獎金": "薪金", "佣金": "薪金"
    ]
    /// 對應去現有分類嗰陣嘅預設建議。
    static let suggestedMap: [String: String] = [
        "拼多多💸": "購物", "拼多多": "購物", "服飾": "購物", "美容": "購物", "家居": "家居水電",
        // Round15：稅務／強積金以前冇建議，預覽預設對應去「購物」，
        // 用戶唔改就成批稅款／供款變購物支出。建議「其他」（用戶可改
        // 做新分類）；差餉／地租建議家居水電，同 parser 分類一致。
        "稅務": "其他", "稅款": "其他", "交稅": "其他", "薪俸稅": "其他",
        "強積金": "其他", "MPF": "其他", "mpf": "其他", "供款": "其他",
        "差餉": "家居水電", "地租": "家居水電",
        // Round18：寵物分類預設建議雜費（跟 parser 慣例），唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂「貓咪」分類嗰陣照用自訂。
        "寵物": "雜費", "貓咪": "雜費", "狗狗": "雜費", "獸醫": "雜費",
        "寵物美容": "雜費", "寵物用品": "雜費", "寵物食品": "雜費",
        "貓糧": "雜費", "狗糧": "雜費",
        // Round19：長者／父母醫療照顧分類預設建議醫療（跟
        // parser 慣例），孝親／家用建議家居水電，唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂分類照用自訂。
        "長者醫療": "醫療", "父母醫療": "醫療", "護老": "醫療",
        "安老": "醫療", "陪診": "醫療", "覆診": "醫療",
        "藥費": "醫療", "保健": "醫療", "醫療保險": "醫療",
        "孝親": "家居水電", "家用": "家居水電",
        // Round20：學生開支分類預設建議教育（跟 parser 慣例），
        // 零用錢建議家居水電、獎學金建議薪金，唔好跌去預覽
        // 預設嘅「購物」；用戶已有自訂分類照用自訂。
        "學費": "教育", "補習": "教育", "校服": "教育",
        "書簿": "教育", "子女教育": "教育", "學生開支": "教育",
        "興趣班": "教育", "考試費": "教育",
        "零用錢": "家居水電", "獎學金": "薪金", "助學金": "薪金",
        // Round21：自由工作／gig 分類預設建議（跟 parser 慣例）：
        // 收入建議薪金、營運開支建議雜費、利得稅建議其他、
        // 軟件訂閱建議訂閱，唔好跌去預覽預設嘅「購物」；
        // 用戶已有自訂分類照用自訂（suggestedMap 唔蓋過自訂）。
        "兼職收入": "薪金", "自由工作收入": "薪金", "自由工作": "薪金",
        "稿費": "薪金", "版稅": "薪金", "平台結算": "薪金",
        "車手收入": "薪金", "接案收入": "薪金",
        "商業登記": "雜費", "會計": "雜費", "審計": "雜費",
        "工作室": "雜費", "共享工作空間": "雜費", "平台抽佣": "雜費",
        "營運開支": "雜費", "生意開支": "雜費", "器材": "購物",
        "利得稅": "其他", "軟件訂閱": "訂閱",
        // Round22：車主養車分類預設建議交通（跟 parser 慣例），
        // 唔好跌去預覽預設嘅「購物」；用戶已有自訂「養車」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "汽車": "交通", "養車": "交通", "車主開支": "交通",
        "私家車": "交通", "停車": "交通", "泊車": "交通",
        "車位": "交通", "油費": "交通", "車保": "交通",
        "牌費": "交通", "隧道費": "交通", "汽車維修": "交通",
        "驗車": "交通", "洗車": "交通", "充電": "交通",
        // Round23：業主／按揭分類預設建議家居水電（跟 parser
        // 慣例），唔好跌去預覽預設嘅「購物」；用戶已有自訂
        // 「供樓」分類照用自訂（suggestedMap 唔蓋過自訂）。
        "按揭": "家居水電", "供樓": "家居水電", "樓按": "家居水電",
        "管理費": "家居水電", "物業管理": "家居水電",
        "家居保險": "家居水電", "火險": "家居水電",
        "裝修": "家居水電", "維修基金": "家居水電",
        "業主開支": "家居水電", "收租": "家居水電",
        "租金收入": "家居水電",
        // Round24：投資分類預設建議其他（跟 parser 慣例：
        // 股息／利息收入同證券費用都歸其他，買賣本金係轉賬），
        // 唔好跌去預覽預設嘅「購物」；用戶已有自訂「投資」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "投資": "其他", "股票": "其他", "股息": "其他",
        "派息": "其他", "基金": "其他", "債券": "其他",
        "證券": "其他", "定期存款": "其他", "利息收入": "其他",
        "投資收入": "其他", "投資開支": "其他", "證券佣金": "其他",
        // Round25：婚禮分類預設建議社交（跟 parser 慣例：
        // 婚宴酒席／婚紗攝影／過大禮／人情禮金都歸社交），
        // 唔好跌去預覽預設嘅「購物」；用戶已有自訂「結婚」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "結婚": "社交", "婚禮": "社交", "婚宴": "社交",
        "酒席": "社交", "人情": "社交", "禮金": "社交",
        "婚紗": "社交", "蜜月": "社交", "結婚開支": "社交",
        "婚禮開支": "社交",
        // Round26：育兒分類預設建議按性質分（跟 parser 慣例：
        // 消耗品超市、產檢兒科醫療、託嬰教育、陪月家居、
        // 滿月社交、用品購物、生育津貼薪金），唔好跌去預覽
        // 預設嘅「購物」；用戶已有自訂「育兒」分類照用自訂
        // （suggestedMap 唔蓋過自訂）。
        "育兒": "超市", "育兒開支": "超市", "寶寶開支": "超市",
        "嬰兒用品": "超市", "母嬰用品": "超市", "奶粉": "超市",
        "尿片": "超市", "產檢": "醫療", "分娩": "醫療",
        "兒科": "醫療", "託嬰": "教育", "育嬰": "教育",
        "幼兒教育": "教育", "陪月": "家居水電",
        "月子": "家居水電", "滿月": "社交", "百日宴": "社交",
        "嬰兒車": "購物", "童裝": "服飾", "生育津貼": "薪金",
        "育兒津貼": "薪金",
        // Round27：裝修分類預設建議按性質分（跟 parser
        // 慣例：工程服務家居水電、傢俬建材購物、津貼資助
        // 薪金；「裝修」本身 Round23 已建議家居水電），
        // 唔好跌去預覽預設嘅「購物」；用戶已有自訂「裝修」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "裝修開支": "家居水電", "翻新": "家居水電",
        "室內設計": "家居水電", "泥水": "家居水電",
        "油漆工程": "家居水電", "廚櫃": "家居水電",
        "衣櫃": "家居水電", "防水": "家居水電",
        "除甲醛": "家居水電", "入伙清潔": "家居水電",
        "傢俬": "購物", "家具": "購物", "窗簾": "購物",
        "燈飾": "購物", "建材": "購物", "五金": "購物",
        "裝修津貼": "薪金", "裝修資助": "薪金",
        // Round28：退休分類預設建議按性質分（跟 parser
        // 慣例：退休金／長俸／年金派發／長者津貼薪金、
        // 供款保費／安老按揭其他、歡送宴社交），唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂「退休」分類照
        // 用自訂（suggestedMap 唔蓋過自訂）。
        "退休金": "薪金", "長俸": "薪金", "年金": "薪金",
        "年金派發": "薪金", "退休收入": "薪金",
        "高齡津貼": "薪金", "長者生活津貼": "薪金",
        "生果金": "薪金",
        "退休": "其他", "退休儲蓄": "其他",
        "自願性供款": "其他", "可扣稅自願性供款": "其他",
        "年金保費": "其他", "退休保險": "其他",
        "安老按揭": "其他", "強積金提取": "其他",
        "退休歡送": "社交", "歡送宴": "社交",
        // Round29：緊急基金分類預設建議按性質分（跟 parser
        // 慣例：存入提取利息其他、緊急援助金薪金、捐款
        // 雜費），唔好跌去預覽預設嘅「購物」；用戶已有
        // 自訂「緊急基金」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。
        "緊急基金": "其他", "應急基金": "其他",
        "緊急儲備": "其他", "應急儲備": "其他",
        "應急錢": "其他", "備用金": "其他",
        "緊急備用金": "其他", "儲蓄": "其他",
        "緊急援助金": "薪金", "緊急救濟金": "薪金",
        "緊急基金利息": "其他", "緊急基金捐款": "雜費",
        "慈善捐款": "雜費",
        // Round30：債務分類預設建議按性質分（跟 parser
        // 慣例：還卡數／貸款供款／財務費用其他、學生
        // 貸款還款教育），唔好跌去預覽預設嘅「購物」；
        // 用戶已有自訂「貸款」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。
        "私人貸款": "其他", "個人貸款": "其他",
        "稅務貸款": "其他", "貸款還款": "其他",
        "貸款供款": "其他", "債務": "其他",
        "還債": "其他", "卡數": "其他",
        "信用卡還款": "其他", "還卡數": "其他",
        "分期付款": "其他", "分期": "其他",
        "財務費用": "其他", "循環利息": "其他",
        "遲繳費": "其他", "結餘轉戶": "其他",
        "學生貸款還款": "教育", "學貸還款": "教育",
        // Round31：慈善分類預設建議雜費（跟 parser 慣例：
        // 捐款／月捐／助養／機構捐款一律雜費；「慈善捐款」
        // Round29 已建議雜費），唔好跌去預覽預設嘅「購物」；
        // 用戶已有自訂「慈善」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。
        "捐款": "雜費", "月捐": "雜費", "慈善": "雜費",
        "善款": "雜費", "捐贈": "雜費", "助養兒童": "雜費",
        "賑災": "雜費", "賣旗": "雜費", "公益金": "雜費",
        "可扣稅捐款": "雜費", "籌款": "雜費",
        // Round32：副業分類預設建議按方向分（跟 parser
        // 慣例：副業／轉賣／代購團購／廣告收益／補習收入
        // 薪金，入貨／檔租／寄賣雜費），唔好跌去預覽預設
        // 嘅「購物」；用戶已有自訂「副業」分類照用自訂
        // （suggestedMap 唔蓋過自訂）。
        "副業": "薪金", "副業收入": "薪金",
        "二手轉賣": "薪金", "轉賣收入": "薪金",
        "代購收入": "薪金", "團購收入": "薪金",
        "市集收入": "薪金", "擺檔收入": "薪金",
        "廣告收益": "薪金", "補習收入": "薪金",
        "寄賣收入": "薪金", "手作收入": "薪金",
        "副業開支": "雜費", "入貨": "雜費",
        "入貨成本": "雜費", "檔租": "雜費",
        "攤位費": "雜費", "寄賣": "雜費",
        // Round33：搬屋分類預設建議家居水電（跟 parser
        // 慣例：搬運／迷你倉／租金按金／交吉清潔／按金
        // 退回一律家居），唔好跌去預覽預設嘅「購物」；
        // 用戶已有自訂「搬屋」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。
        "搬屋": "家居水電", "搬屋開支": "家居水電",
        "搬屋費": "家居水電", "搬運": "家居水電",
        "迷你倉": "家居水電", "倉租": "家居水電",
        "租倉": "家居水電", "租金按金": "家居水電",
        "上期按金": "家居水電", "兩按一上": "家居水電",
        "按金": "家居水電", "押金": "家居水電",
        "按金退回": "家居水電", "退租按金": "家居水電",
        "交吉清潔": "家居水電", "退租清潔": "家居水電",
        "棄置傢俬": "家居水電", "吊運": "家居水電",
        "寬頻搬遷": "家居水電", "轉名費": "家居水電",
        // Round34：移民分類預設建議雜費（跟 parser 慣例：
        // 簽證／護照／移民顧問／公證／簽證費退款一律
        // 雜費），唔好跌去預覽預設嘅「購物」；用戶已有
        // 自訂「移民」分類照用自訂（suggestedMap 唔蓋過
        // 自訂）。
        "移民": "雜費", "移民開支": "雜費",
        "移民費": "雜費", "移民顧問": "雜費",
        "移民律師": "雜費", "移民體檢": "雜費",
        "簽證": "雜費", "簽證費": "雜費",
        "工作簽證": "雜費", "學生簽證": "雜費",
        "配偶簽證": "雜費", "受養人簽證": "雜費",
        "醫療附加費": "雜費", "高才通": "雜費",
        "護照": "雜費", "護照續期": "雜費",
        "身份證": "雜費", "良民證": "雜費",
        "公證": "雜費", "簽證費退款": "雜費",
        // Round35 compile sweep 修 Round34：suggestedMap
        // 係 exact-key 對應，parser 認得嘅身份證補領／
        // 公證費／永居申請等分類名以前冇 key，匯入跌
        // 「其他」；移民／簽證津貼跟 parser 歸薪金。
        "移民申請": "雜費", "簽證申請": "雜費",
        "移民保險": "雜費", "永居申請": "雜費",
        "居留權申請": "雜費", "入境處收費": "雜費",
        "身份證補領": "雜費", "補領身份證": "雜費",
        "公證費": "雜費", "學歷認證": "雜費",
        "醫療附加費退款": "雜費", "移民費退款": "雜費",
        "移民津貼": "薪金", "簽證津貼": "薪金",
        // Round35：護老分類預設建議醫療（跟 parser 慣例：
        // 院舍／社區照顧／暫託／認知障礙／院舍按金退回
        // 一律醫療；「護老／安老」上面已建議醫療），唔好
        // 跌去預覽預設嘅「購物」；用戶已有自訂「院舍」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "院舍": "醫療", "院舍月費": "醫療",
        "院舍按金": "醫療", "院舍按金退回": "醫療",
        "社區照顧": "醫療", "社區照顧券": "醫療",
        "日間照顧": "醫療", "暫託": "醫療",
        "長者照顧": "醫療", "護老開支": "醫療",
        "認知障礙": "醫療", "護養院": "醫療",
        "長期護理": "醫療", "居家安老": "醫療",
        // Round36 compile sweep 修 Round35：suggestedMap
        // 係 exact-key 對應，parser 認得嘅護老費／院舍
        // 費用／暫託費／認知訓練／輔具等分類名以前冇
        // key，匯入跌「其他」；照顧者／護老者津貼跟
        // parser 歸薪金，唔俾護老醫療搶走。
        "護老費": "醫療", "長者照顧費": "醫療",
        "院舍費用": "醫療", "院舍費": "醫療",
        "院舍宿位": "醫療", "院舍券": "醫療",
        "長者院舍": "醫療", "安老宿位": "醫療",
        "宿位費": "醫療", "安老服務": "醫療",
        "長者服務費": "醫療", "社區照顧服務券": "醫療",
        "社區照顧服務": "醫療", "日間照顧中心": "醫療",
        "長者日間照顧": "醫療", "暫託宿位": "醫療",
        "長者暫託": "醫療", "暫託服務": "醫療",
        "暫託費": "醫療", "喘息服務": "醫療",
        "護老者支援": "醫療", "照顧者支援": "醫療",
        "認知障礙症": "醫療", "腦退化": "醫療",
        "認知訓練": "醫療", "輔具租借": "醫療",
        "護理床": "醫療", "氧氣機": "醫療",
        "防褥瘡床褥": "醫療", "樂齡家居改裝": "醫療",
        "扶手安裝": "醫療", "院舍費退款": "醫療",
        "暫託費退款": "醫療",
        "照顧者津貼": "薪金", "護老者津貼": "薪金",
        // Round36：外傭分類預設建議家居水電（跟 parser
        // 慣例：月薪／膳食津貼／中介費／保險／簽證費／
        // 機票／驗身／長期服務金／中介費退款一律家居），
        // 唔好跌去預覽預設嘅「購物」；用戶已有自訂「外傭」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        "外傭": "家居水電", "家傭": "家居水電",
        "工人姐姐": "家居水電", "菲傭": "家居水電",
        "印傭": "家居水電",
        "外傭開支": "家居水電", "家傭開支": "家居水電",
        "外傭月薪": "家居水電", "家傭月薪": "家居水電",
        "外傭膳食津貼": "家居水電",
        "外傭中介費": "家居水電", "僱傭中心": "家居水電",
        "外傭保險": "家居水電", "家傭保險": "家居水電",
        "外傭簽證費": "家居水電", "外傭機票": "家居水電",
        "外傭驗身費": "家居水電",
        "外傭長期服務金": "家居水電",
        "外傭中介費退款": "家居水電",
        "外傭機票退款": "家居水電",
        "鐘點工": "家居水電", "鐘點清潔": "家居水電",
        // Round37 compile sweep 修 Round36：泰傭緬傭／
        // 家傭膳食津貼中介費／姐姐月薪／保險退款分類名
        // 以前跌去預覽預設「購物」。
        "泰傭": "家居水電", "緬傭": "家居水電",
        "家傭膳食津貼": "家居水電",
        "家傭中介費": "家居水電", "姐姐月薪": "家居水電",
        "鐘點傭工": "家居水電",
        "外傭保險退款": "家居水電",
        "家傭中介費退款": "家居水電",
        // Round37：學校分類預設建議按方向分（跟 parser
        // 慣例：學校雜費／債券／提名權／家教會／暑期班
        // 同退款一律教育，學生津貼／持續進修基金資助
        // 一律薪金），唔好跌去預覽預設嘅「購物」；用戶
        // 已有自訂「學校」分類照用自訂（suggestedMap
        // 唔蓋過自訂）。
        "學校": "教育", "學校開支": "教育",
        "學校雜費": "教育", "學校債券": "教育",
        "提名權": "教育", "家教會": "教育",
        "家教會費": "教育", "校友會費": "教育",
        "聯招": "教育", "毅進": "教育",
        "暑期班": "教育", "校鞋": "教育",
        "訂飯": "教育", "朗誦節": "教育",
        "校隊": "教育", "樂團": "教育",
        "模擬試": "教育", "公開試": "教育",
        "文憑試": "教育", "劍橋英語": "教育",
        "鋼琴考試": "教育", "學童牙科": "教育",
        "學生健康服務": "教育", "堂費": "教育",
        "圖書費": "教育", "學校活動": "教育",
        "直資學校": "教育", "私立學校": "教育",
        "國際學校": "教育", "小一註冊": "教育",
        "中一註冊": "教育", "學位申請": "教育",
        "學校繳費": "教育", "校園繳費": "教育",
        "特定用途費": "教育", "學校債券退款": "教育",
        "學費退款": "教育", "留位費退款": "教育",
        "校巴費": "教育", "午膳費退款": "教育",
        "學生津貼": "薪金", "上網費津貼": "薪金",
        "學費津貼": "薪金", "開學津貼": "薪金",
        "學童津貼": "薪金", "持續進修基金": "薪金",
        "持續進修基金資助": "薪金",
        // Round38 compile sweep 修 Round37：退回／退款
        // 複合分類名、訂飯費／暑期課程／校友會／學校
        // 保險按金、書簿車船津貼學生資助以前跌去預覽
        // 預設「購物」。
        "學校雜費退款": "教育", "學校雜費退回": "教育",
        "學費退回": "教育", "家教會費退款": "教育",
        "訂飯費": "教育", "暑期課程": "教育",
        "校友會": "教育", "學校保險": "教育",
        "學校按金": "教育", "提名權費": "教育",
        "學校活動費": "教育", "留位費退回": "教育",
        "校巴費退回": "教育",
        "書簿津貼": "薪金", "車船津貼": "薪金",
        "學生資助": "薪金",
        // Round38：喪禮分類預設建議按方向分（跟 parser
        // 慣例：殯儀費／龕位／墓地／花圈帛金同收到帛
        // 金／退款一律社交，殮葬費津貼／恩恤金一律薪
        // 金），唔好跌去預覽預設嘅「購物」；用戶已有自
        // 訂「喪禮」分類照用自訂（suggestedMap 唔蓋過
        // 自訂）。
        "喪禮": "社交", "喪禮開支": "社交",
        "白事": "社交", "白事開支": "社交",
        "殯儀": "社交", "殯儀費": "社交",
        "喪禮費": "社交", "殯葬費": "社交",
        "殮葬費": "社交", "喪葬費": "社交",
        "帛金": "社交", "收到帛金": "社交",
        "帛金收入": "社交", "花圈": "社交",
        "龕位": "社交", "龕位費": "社交",
        "骨灰龕": "社交", "墓地": "社交",
        "墓地費": "社交", "墓碑": "社交",
        "靈位": "社交", "香燭": "社交",
        "紙紮": "社交", "祭品": "社交",
        "打齋": "社交", "火葬費": "社交",
        "棺木": "社交", "壽衣": "社交",
        "喪宴": "社交", "纓紅宴": "社交",
        "喪禮訂金": "社交", "殯儀訂金": "社交",
        "殯儀費退款": "社交", "殯儀費退回": "社交",
        "喪禮費退款": "社交", "喪禮費退回": "社交",
        "龕位退款": "社交", "龕位退回": "社交",
        "墓地退款": "社交",
        "殮葬費津貼": "薪金", "喪葬津貼": "薪金",
        "殮葬補助": "薪金", "恩恤金": "薪金",
        "撫恤金": "薪金",
        // Round39 compile sweep 修 Round38：花圈費／骨
        // 灰龕位／靈位年費／墓地管理費／死亡登記費／
        // 打齋費／退款退回複合名／殮葬津貼補助等分類
        // 名以前跌去預覽預設「購物」。
        "花圈費": "社交", "骨灰龕位": "社交",
        "龕位年費": "社交", "靈位費": "社交",
        "靈位年費": "社交", "墓地管理費": "社交",
        "死亡登記費": "社交", "打齋費": "社交",
        "香燭費": "社交", "骨灰龕退款": "社交",
        "骨灰龕退回": "社交", "墓地退回": "社交",
        "靈位退款": "社交", "靈位退回": "社交",
        "帛金退款": "社交", "帛金退回": "社交",
        "長生店": "社交", "殯儀館": "社交",
        "守夜費": "社交", "出殯費": "社交",
        "火化費": "社交", "土葬費": "社交",
        "墓碑費": "社交", "牌位費": "社交",
        "吉儀": "社交", "解穢酒": "社交",
        "花牌費": "社交", "紙紮費": "社交",
        "祭品費": "社交", "法事費": "社交",
        "殮葬津貼": "薪金", "喪葬補助": "薪金",
        "喪假薪酬": "薪金",
        // Round39：法律分類預設建議其他（跟 parser 慣
        // 例：律師費／訴訟費／法庭罰款／調解仲裁同賠
        // 償金／和解金／退款一律其他，律師薪金一律薪
        // 金），唔好跌去預覽預設嘅「購物」；用戶已有
        // 自訂「法律」分類照用自訂（suggestedMap 唔蓋
        // 過自訂）。
        "法律": "其他", "法律開支": "其他",
        "法律費用": "其他", "律師": "其他",
        "律師費": "其他", "法律諮詢": "其他",
        "法律顧問": "其他", "訴訟": "其他",
        "訴訟費": "其他", "訟費": "其他",
        "法庭費": "其他", "法庭罰款": "其他",
        "罰款": "其他", "調解": "其他",
        "調解費": "其他", "仲裁": "其他",
        "仲裁費": "其他", "法援": "其他",
        "法援分擔費": "其他", "法律援助": "其他",
        "保釋金": "其他", "遺囑": "其他",
        "平安紙": "其他", "離婚律師費": "其他",
        "遺囑律師費": "其他", "賠償金": "其他",
        "和解金": "其他", "收到賠償金": "其他",
        "收到和解金": "其他", "律師費退款": "其他",
        "律師費退回": "其他", "保釋金退回": "其他",
        "收到遺產": "其他",
        "律師薪金": "薪金", "法律顧問收入": "薪金",
        // Round40 compile sweep 修 Round39：法律複合分
        // 類名以前跌去預覽預設「購物」；律師工資／收入
        // 複合名建議薪金，唔好俾其他建議蓋過。
        "法律諮詢費": "其他", "法律顧問費": "其他",
        "律師訂金": "其他", "律師尾款": "其他",
        "律師會年費": "其他", "出庭費": "其他",
        "聆訊費": "其他", "離婚訴訟費": "其他",
        "家事訴訟費": "其他", "遺囑費": "其他",
        "平安紙費": "其他", "持久授權書費": "其他",
        "遺產承辦費": "其他", "入稟費": "其他",
        "小額錢債審裁處": "其他", "勞資審裁處": "其他",
        "勞資審裁處費": "其他", "調解員費": "其他",
        "仲裁員費": "其他", "法援費": "其他",
        "法律援助費": "其他", "法律援助申請費": "其他",
        "破產呈請費": "其他", "清盤呈請費": "其他",
        "合約審閱費": "其他", "宣誓費": "其他",
        "律師樓": "其他", "支付賠償金": "其他",
        "支付和解金": "其他", "訟費補償": "其他",
        "遺產收入": "其他", "法援資助": "其他",
        "法庭費退款": "其他", "法庭費退回": "其他",
        "訴訟費退款": "其他", "訴訟費退回": "其他",
        "調解費退款": "其他", "調解費退回": "其他",
        "仲裁費退款": "其他", "仲裁費退回": "其他",
        "律師訂金退款": "其他", "律師訂金退回": "其他",
        "保釋金退款": "其他",
        "律師工資": "薪金", "律師人工": "薪金",
        "律師收入": "薪金", "律師費收入": "薪金",
        "法律服務收入": "薪金", "法律顧問費收入": "薪金",
        // Round40：保險分類預設建議按性質分（跟 parser
        // 慣例：一般／人壽／儲蓄／旅遊／意外／責任／勞
        // 工／家居火險家居水電、醫療危疾自願醫保醫療、
        // 車保交通、寵物移民雜費、學生教育、婚禮社交、
        // 年金 QDAP 其他、保險代理佣金薪金；家居保險／
        // 火險／醫療保險／車保／外傭保險／學校保險／年
        // 金保費／退休保險上面已建議），唔好跌去預覽預
        // 設嘅「購物」；用戶已有自訂「保險」分類照用自
        // 訂（suggestedMap 唔蓋過自訂）。
        "保險": "家居水電", "保險費": "家居水電",
        "保費": "家居水電", "人壽保險": "家居水電",
        "壽險": "家居水電", "儲蓄保險": "家居水電",
        "投資相連保險": "家居水電", "投連險": "家居水電",
        "意外保險": "家居水電", "旅遊保險": "家居水電",
        "責任保險": "家居水電", "勞工保險": "家居水電",
        "僱員補償保險": "家居水電",
        "團體保險": "家居水電", "商舖保險": "家居水電",
        "按揭保險": "家居水電", "大廈保險": "家居水電",
        "住宅保險": "家居水電", "搬屋保險": "家居水電",
        "法律保險": "家居水電",
        "保險賠償": "家居水電", "人壽保險賠償": "家居水電",
        "保費退款": "家居水電", "保費退回": "家居水電",
        "退保金": "家居水電", "滿期金": "家居水電",
        "保單紅利": "家居水電", "理賠金": "家居水電",
        "住院保險": "醫療", "危疾保險": "醫療",
        "自願醫保": "醫療", "VHIS": "醫療",
        "癌症保險": "醫療", "長期護理保險": "醫療",
        "生育保險": "醫療", "孕婦保險": "醫療",
        "團體醫療保險": "醫療", "醫保": "醫療",
        "危疾": "醫療", "醫療保險賠償": "醫療",
        "危疾賠償": "醫療",
        "汽車保險": "交通", "車輛保險": "交通",
        "車保賠償": "交通", "車保退款": "交通",
        "寵物保險": "雜費",
        "學生保險": "教育", "學童保險": "教育",
        "教育保險": "教育",
        "婚禮保險": "社交", "結婚保險": "社交",
        "QDAP": "其他", "扣稅年金": "其他",
        "延期年金": "其他", "合資格延期年金": "其他",
        "保險佣金": "薪金", "保險代理收入": "薪金",
        "保險經紀收入": "薪金", "保險公司薪金": "薪金",
        // Round41 compile sweep 修 Round40：保險複合分
        // 類名同保險工資收入建議（跟 parser 性質分類一
        // 致），以前跌去預覽預設「購物」／其他。
        "保險顧問費": "家居水電", "保險經紀費": "家居水電",
        "保險代理費": "家居水電", "續保費": "家居水電",
        "首期保費": "家居水電", "續期保費": "家居水電",
        "保費徵費": "家居水電", "退保退款": "家居水電",
        "理賠款": "家居水電", "保單派息": "家居水電",
        "生存金": "家居水電", "期滿金": "家居水電",
        "意外賠償": "家居水電",
        "家居保險退款": "家居水電", "家居保險退回": "家居水電",
        "旅遊保險退款": "家居水電", "旅遊保險退回": "家居水電",
        "人壽保險退款": "家居水電", "人壽保險退回": "家居水電",
        "意外保險退款": "家居水電", "意外保險退回": "家居水電",
        "住院賠償": "醫療", "醫療賠償": "醫療",
        "醫療保險退款": "醫療", "醫療保險退回": "醫療",
        "車保退回": "交通",
        "寵物保險賠償": "雜費", "寵物保險退款": "雜費",
        "寵物保險退回": "雜費",
        "學生保險退款": "教育", "學生保險退回": "教育",
        "學校保險退款": "教育", "學校保險退回": "教育",
        "保險工資": "薪金", "保險收入": "薪金",
        "保險員工薪金": "薪金", "理財顧問佣金": "薪金",
        // Round41：健身分類預設建議按性質分（跟 parser
        // 慣例：健身／瑜伽／普拉提／私人教練／康文署場
        // 地／賽事報名娛樂、用品購物、教練課程教育、運
        // 動治療醫療、教練收入同健身津貼薪金），唔好跌
        // 去預覽預設嘅「購物」；用戶已有自訂「健身」分
        // 類照用自訂（suggestedMap 唔蓋過自訂）。
        "健身": "娛樂", "健身開支": "娛樂",
        "健身月費": "娛樂", "健身年費": "娛樂",
        "健身會籍": "娛樂", "健身中心": "娛樂",
        "健身室": "娛樂", "瑜伽": "娛樂",
        "瑜珈": "娛樂", "瑜伽堂": "娛樂",
        "普拉提": "娛樂", "私人教練": "娛樂",
        "健身教練": "娛樂", "康文署": "娛樂",
        "體育館": "娛樂", "羽毛球場": "娛樂",
        "網球場": "娛樂", "游泳池": "娛樂",
        "馬拉松": "娛樂", "馬拉松報名": "娛樂",
        "運動": "娛樂", "運動開支": "娛樂",
        "健身退款": "娛樂", "健身月費退款": "娛樂",
        "會籍退款": "娛樂", "瑜伽退款": "娛樂",
        "場地租用退款": "娛樂",
        "健身用品": "購物", "運動用品": "購物",
        "瑜伽墊": "購物", "蛋白粉": "購物",
        "運動鞋": "購物",
        "健身教練課程": "教育", "瑜伽導師課程": "教育",
        "運動治療": "醫療",
        "健身教練收入": "薪金", "私人教練收入": "薪金",
        "瑜伽導師收入": "薪金", "教練收入": "薪金",
        "健身津貼": "薪金", "運動津貼": "薪金",
        // Round42 compile sweep 修 Round41：健身退回複
        // 合分類名建議娛樂（跟 parser 性質分類一致），
        // 以前跌去預覽預設「購物」／其他。
        "健身退回": "娛樂", "健身月費退回": "娛樂",
        "健身會籍退回": "娛樂", "會籍退回": "娛樂",
        "會費退回": "娛樂", "瑜伽退回": "娛樂",
        "瑜伽堂退回": "娛樂", "普拉提退回": "娛樂",
        "私人教練退回": "娛樂", "場地租用退回": "娛樂",
        "馬拉松報名退回": "娛樂",
        // Round42 compile sweep 修 Round41：健身退款複
        // 合分類名同場地用品課程治療薪金建議（跟 parser
        // 性質分類一致），以前跌去預覽預設「購物」。
        "健身年費退款": "娛樂", "普拉提退款": "娛樂",
        "私人教練退款": "娛樂", "康文署退款": "娛樂",
        "會費退款": "娛樂", "瑜伽堂退款": "娛樂",
        "場地租用": "娛樂", "健身堂費": "娛樂",
        "入會費": "娛樂", "會籍費": "娛樂",
        "續會費": "娛樂", "壁球場": "娛樂",
        "攀石": "娛樂", "泰拳": "娛樂",
        "保齡": "娛樂", "溜冰": "娛樂",
        "健身按金": "娛樂", "健身預繳": "娛樂",
        "啞鈴": "購物", "跑鞋": "購物",
        "泳衣": "購物",
        "普拉提導師課程": "教育",
        "兒童瑜伽班": "教育",
        "運動復康": "醫療",
        "健身工資": "薪金", "健身收入": "薪金",
        "教練佣金": "薪金",
        // Round42：興趣分類預設建議按性質分（跟 parser
        // 慣例：工作坊堂費營地門票體驗娛樂、樂器用品器
        // 材購物、導師認證課程教育、導師收入同興趣津貼
        // 薪金），唔好跌去預覽預設嘅「購物」；用戶已有
        // 自訂「興趣」分類照用自訂（suggestedMap 唔蓋過
        // 自訂）。兒童「興趣班」照舊教育，唔入呢度。
        "興趣": "娛樂", "興趣開支": "娛樂",
        "興趣堂": "娛樂", "興趣堂費": "娛樂",
        "工作坊": "娛樂", "工作坊費": "娛樂",
        "陶藝": "娛樂", "陶藝工作坊": "娛樂",
        "花藝": "娛樂", "烹飪": "娛樂",
        "烘焙": "娛樂", "鋼琴堂": "娛樂",
        "結他堂": "娛樂", "音樂堂": "娛樂",
        "舞蹈堂": "娛樂", "書法": "娛樂",
        "露營": "娛樂", "營地費": "娛樂",
        "行山": "娛樂", "釣魚": "娛樂",
        "潛水": "娛樂", "密室逃脫": "娛樂",
        "劇本殺": "娛樂", "博物館門票": "娛樂",
        "展覽門票": "娛樂", "演奏會門票": "娛樂",
        "工作坊退款": "娛樂", "工作坊退回": "娛樂",
        "興趣堂退款": "娛樂", "營地費退款": "娛樂",
        "門票退款": "娛樂", "門票退回": "娛樂",
        "興趣用品": "購物", "樂器": "購物",
        "鋼琴": "購物", "結他": "購物",
        "小提琴": "購物", "相機": "購物",
        "鏡頭": "購物", "模型": "購物",
        "帳篷": "購物", "露營用品": "購物",
        "行山鞋": "購物", "魚竿": "購物",
        "畫具": "購物", "黑膠唱片": "購物",
        "耳機": "購物", "盆栽": "購物",
        "桌遊": "購物",
        "鋼琴導師課程": "教育", "樂理課程": "教育",
        "品酒課程": "教育", "咖啡師課程": "教育",
        "興趣導師收入": "薪金", "鋼琴老師收入": "薪金",
        "教琴收入": "薪金", "工作坊收入": "薪金",
        "興趣津貼": "薪金",
        // Round43：餐飲分類預設建議按性質分（跟 parser
        // 慣例：茶餐廳大排檔點心糖水外賣火鍋咖啡手搖餐
        // 券到會餐飲、買餸食材超市、廚具餐具咖啡豆茶葉
        // 酒舖購物、烹飪班廚藝課程教育、壽宴生日宴社
        // 交、餐廳入貨食材入貨雜費、廚師收入餐飲津貼薪
        // 金），唔好跌去預覽預設嘅「購物」；用戶已有自
        // 訂「飲食」分類照用自訂（suggestedMap 唔蓋過自
        // 訂）。「飲食」本身 Round11 已自動對餐飲。
        "外食": "餐飲", "餐費": "餐飲", "伙食": "餐飲",
        "茶餐廳": "餐飲", "大排檔": "餐飲",
        "點心": "餐飲", "飲茶": "餐飲", "糖水": "餐飲",
        "甜品": "餐飲", "外賣": "餐飲", "火鍋": "餐飲",
        "燒肉": "餐飲", "壽司": "餐飲", "拉麵": "餐飲",
        "咖啡": "餐飲", "手搖": "餐飲", "奶茶": "餐飲",
        "麵包": "餐飲", "蛋糕": "餐飲", "盆菜": "餐飲",
        "到會": "餐飲", "餐券": "餐飲", "食券": "餐飲",
        "餐飲退款": "餐飲", "外賣退款": "餐飲",
        "買餸": "超市", "餸菜": "超市", "食材": "超市",
        "廚具": "購物", "餐具": "購物",
        "咖啡豆": "購物", "茶葉": "購物", "酒舖": "購物",
        "烹飪班": "教育", "廚藝課程": "教育",
        "壽宴": "社交", "生日宴": "社交",
        "餐廳入貨": "雜費", "食材入貨": "雜費",
        "餐廳收入": "薪金", "廚師收入": "薪金",
        "餐飲津貼": "薪金", "膳食津貼": "薪金",
        // Round44：買餸分類預設建議按性質分（跟 parser
        // 慣例：超市街市菜檔雜貨日用品食材一律超市、超
        // 市入貨街市檔租雜費、超市收入菜檔收入買餸津貼
        // 薪金），唔好跌去預覽預設嘅「購物」；用戶已有
        // 自訂「買餸」分類照用自訂（suggestedMap 唔蓋過
        // 自訂）。「超市」本身係分類名，唔使入表。
        "街市": "超市", "菜檔": "超市",
        "肉檔": "超市", "魚檔": "超市",
        "雜貨": "超市", "日用品": "超市",
        "蔬菜": "超市", "生果": "超市",
        "水果": "超市", "肉類": "超市",
        "海鮮": "超市", "超市開支": "超市",
        "買餸開支": "超市", "超市送貨費": "超市",
        "超市會員費": "超市", "超市禮券": "超市",
        "超市退款": "超市", "買餸退款": "超市",
        "超市入貨": "雜費", "街市檔租": "雜費",
        "超市租金": "雜費", "超市人工": "雜費",
        "超市收入": "薪金", "菜檔收入": "薪金",
        "買餸津貼": "薪金", "超市津貼": "薪金",
        // Round45：日常交通分類預設建議按性質分（跟
        // parser 慣例：港鐵巴士小巴電車渡輪的士車費月
        // 票一律交通、的士車租小巴租金雜費、交通補貼
        // 車船津貼司機收入薪金），唔好跌去預覽預設嘅
        // 「購物」；用戶已有自訂「交通費」分類照用自訂
        // （suggestedMap 唔蓋過自訂）。「交通」本身係
        // 分類名，唔使入表。
        "車費": "交通", "交通費": "交通",
        "乘車費": "交通", "通勤費": "交通",
        "港鐵": "交通", "輕鐵": "交通",
        "巴士": "交通", "小巴": "交通",
        "電車": "交通", "渡輪": "交通",
        "的士": "交通", "月票": "交通",
        "全月通": "交通", "都會票": "交通",
        "高鐵": "交通", "車費退款": "交通",
        "月票退款": "交通", "的士車租": "雜費",
        "小巴租金": "雜費", "交通補貼": "薪金",
        "交通津貼": "薪金",
        "的士司機收入": "薪金",
        "巴士司機收入": "薪金",
        // Round46 compile sweep 修 Round45：退回複合分
        // 類名、品牌退款、交通開支／專線小巴天星小輪
        // 車票船票建議交通，的士租金車隊租金雜費，司
        // 機工資港鐵工資乘車津貼薪金，唔好跌去「購物
        // ／其他」。
        "車費退回": "交通", "月票退回": "交通",
        "交通退回": "交通", "港鐵退款": "交通",
        "港鐵退回": "交通", "巴士退款": "交通",
        "的士退款": "交通", "全月通退款": "交通",
        "交通開支": "交通", "專線小巴": "交通",
        "天星小輪": "交通", "新渡輪": "交通",
        "金巴": "交通", "穿梭巴士": "交通",
        "車票": "交通", "船票": "交通",
        "的士租金": "雜費", "車隊租金": "雜費",
        "司機工資": "薪金", "港鐵工資": "薪金",
        "乘車津貼": "薪金",
        // Round46：水電煤寬頻電話分類預設建議按性質分
        // （跟 parser 慣例：中電港燈煤氣水務寬頻電話
        // 電費水費一律家居水電、商舖水電電訊公司租金
        // 人工雜費、電費補貼員工薪金薪金），唔好跌去
        // 預覽預設嘅「購物」；用戶已有自訂「水電費」
        // 分類照用自訂（suggestedMap 唔蓋過自訂）。
        // 「家居水電」本身係分類名，唔使入表。
        "電費": "家居水電", "水費": "家居水電",
        "煤氣費": "家居水電", "水電費": "家居水電",
        "水電煤": "家居水電", "寬頻費": "家居水電",
        "寬頻": "家居水電", "上網費": "家居水電",
        "電話費": "家居水電", "固網電話費": "家居水電",
        "手提電話費": "家居水電", "手機月費": "家居水電",
        "漫遊費": "家居水電", "中電": "家居水電",
        "港燈": "家居水電", "煤氣": "家居水電",
        "水務署": "家居水電", "香港寬頻": "家居水電",
        "網上行": "家居水電", "數碼通": "家居水電",
        "中國移動香港": "家居水電",
        "電費退款": "家居水電", "寬頻退款": "家居水電",
        "電費按金退回": "家居水電",
        "商舖水電費": "雜費", "公司水電費": "雜費",
        "電訊公司人工": "雜費",
        "電費補貼": "薪金", "電費紓緩": "薪金",
        "中電員工薪金": "薪金",
        "上網費津貼": "薪金"
    ]

    /// header 欄位正規化：剝 BOM、trim 空白/換行、轉細楷。
    /// 真檔係 BOM + CRLF；BOM 黏住 Date 或自成一行都處理到。
    static func normalizedHeaderFields(_ line: String) -> [String] {
        splitCSVLine(line).map {
            $0.replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        }
    }

    /// 係咪 Ching 匯出格式（header 有 Date/Type/Amount (HKD)/Category/Account）。
    /// 用第一行非空行做 header（同 parse 一致），唔好用 .first：
    /// BOM/前導空行會令 .first 係空字串，誤判唔係 Ching 格式。
    static func isChingCSV(text: String) -> Bool {
        let firstLine = text.components(separatedBy: .newlines)
            .first { !$0.replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        let fields = normalizedHeaderFields(firstLine)
        return fields.contains("date") && fields.contains("type")
            && fields.contains("amount (hkd)") && fields.contains("category")
            && fields.contains("account")
    }

    /// 解析成行。解析唔到嘅行跳過。純函數，方便 unit test。
    static func parse(text: String) -> [ChingCSVRow] {
        var clean = text
        if clean.hasPrefix("\u{FEFF}") {
            clean = String(clean.dropFirst())
        }
        let lines = clean.components(separatedBy: .newlines)
            .filter { !$0.replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard lines.count > 1 else { return [] }
        let header = normalizedHeaderFields(lines[0])
        func column(_ name: String) -> Int? { header.firstIndex(of: name) }
        guard let dateCol = column("date"), let typeCol = column("type"),
              let amountCol = column("amount"), let currencyCol = column("currency"),
              let hkdCol = column("amount (hkd)"), let categoryCol = column("category"),
              let accountCol = column("account") else { return [] }
        let toAccountCol = column("to account")
        let noteCol = column("note")
        let descriptionCol = column("description")

        var rows: [ChingCSVRow] = []
        for (offset, line) in lines.dropFirst().enumerated() {
            let fields = splitCSVLine(line)
            func field(_ index: Int?) -> String {
                guard let index = index, index < fields.count else { return "" }
                return fields[index].trimmingCharacters(in: .whitespaces)
            }
            guard let date = parseDate(field(dateCol)),
                  let amountMinor = minorUnits(field(amountCol), currencyCode: field(currencyCol)) else {
                continue
            }
            let currencyCode = field(currencyCol).uppercased().isEmpty ? "HKD" : field(currencyCol).uppercased()
            let hkdMinor = minorUnits(field(hkdCol), currencyCode: "HKD") ?? 0
            let direction: TransactionDirection
            switch field(typeCol).lowercased() {
            case "income": direction = .income
            case "transfer": direction = .transfer
            default: direction = .expense
            }
            let description = field(descriptionCol)
            let note = field(noteCol)
            let categoryName = field(categoryCol)
            let merchant: String
            if !description.isEmpty {
                merchant = description
            } else if !note.isEmpty {
                merchant = note
            } else if direction == .transfer {
                merchant = AppLanguage.text("轉賬", "Transfer")
            } else {
                merchant = categoryName.isEmpty ? AppLanguage.text("未知商戶", "Unknown merchant") : categoryName
            }
            let accountName = field(accountCol).isEmpty ? "現金" : field(accountCol)
            let destination = field(toAccountCol)
            // Round8：指紋用正規化欄位（引號有無、128.0 vs 128.00、
            // 欄位次序唔同、日期秒數有無都撞得返），唔再用成行原文；
            // 舊原文指紋保留做 legacyFingerprint，去重一齊查。
            let canonical = [
                String(Int(date.timeIntervalSince1970)),
                direction.rawValue,
                String(amountMinor),
                currencyCode,
                String(hkdMinor),
                categoryName,
                accountName,
                destination,
                merchant,
                note
            ].joined(separator: "|")
            let fingerprint = BankMessageParser.fingerprint(for: "ching-csv-v2|" + canonical)
            let legacyFingerprint = BankMessageParser.fingerprint(for: "ching-csv|" + line)
            rows.append(ChingCSVRow(
                id: offset,
                date: date,
                direction: direction,
                amountMinor: amountMinor,
                currencyCode: currencyCode,
                hkdMinor: hkdMinor,
                categoryName: categoryName,
                accountName: accountName,
                destinationAccount: destination,
                merchant: merchant,
                note: note,
                fingerprint: fingerprint,
                legacyFingerprint: legacyFingerprint
            ))
        }
        return rows
    }

    /// 預覽：去重、戶口、唔啱分類。existingFingerprints 包括垃圾桶入面嘅。
    static func preview(
        rows: [ChingCSVRow],
        existingFingerprints: Set<String>,
        knownAccounts: [String],
        knownCategoryNames: Set<String>
    ) -> ChingCSVPreview {
        var seen = existingFingerprints
        var fresh: [ChingCSVRow] = []
        var duplicates = 0
        for row in rows {
            // 新舊指紋任何一個撞到都當重複（舊版匯入存嘅係原文指紋）。
            if seen.contains(row.fingerprint)
                || (!row.legacyFingerprint.isEmpty && seen.contains(row.legacyFingerprint)) {
                duplicates += 1
            } else {
                seen.insert(row.fingerprint)
                if !row.legacyFingerprint.isEmpty {
                    seen.insert(row.legacyFingerprint)
                }
                fresh.append(row)
            }
        }
        var accounts: [String] = []
        for row in fresh {
            if !accounts.contains(row.accountName) { accounts.append(row.accountName) }
            if !row.destinationAccount.isEmpty && !accounts.contains(row.destinationAccount) {
                accounts.append(row.destinationAccount)
            }
        }
        let newAccounts = accounts.filter { !knownAccounts.contains($0) }
        var unmatchedCounts: [String: Int] = [:]
        var unmatchedOrder: [String] = []
        for row in fresh where row.direction != .transfer {
            let name = row.categoryName
            if name.isEmpty || autoMap[name] != nil || knownCategoryNames.contains(name) { continue }
            if unmatchedCounts[name] == nil { unmatchedOrder.append(name) }
            unmatchedCounts[name, default: 0] += 1
        }
        let dates = fresh.map { $0.date }
        return ChingCSVPreview(
            rows: rows,
            freshRows: fresh,
            duplicateCount: duplicates,
            expenseCount: fresh.filter { $0.direction == .expense }.count,
            incomeCount: fresh.filter { $0.direction == .income }.count,
            transferCount: fresh.filter { $0.direction == .transfer }.count,
            fromDate: dates.min(),
            toDate: dates.max(),
            accounts: accounts,
            newAccounts: newAccounts,
            unmatchedCategories: unmatchedOrder.map { (name: $0, count: unmatchedCounts[$0] ?? 0) }
        )
    }

    /// 用戶對每個唔啱分類嘅決定。
    enum CategoryChoice: Equatable {
        case addNew
        case mapTo(String)
    }

    /// 確認匯入：入已確認交易，新增戶口記入 customAccounts，新分類記入 customCategories。
    @MainActor
    static func performImport(
        preview: ChingCSVPreview,
        choices: [String: CategoryChoice],
        context: ModelContext,
        ledgerName: String
    ) -> Int {
        // 新分類先建立（圖示攞名稱入面嘅 emoji，冇就用預設）。
        var customCategories = FeatureStore.customCategories
        for (name, choice) in choices where choice == .addNew {
            if !customCategories.contains(where: { $0.name == name }) {
                customCategories.append(CustomCategory(
                    name: name,
                    icon: emojiIcon(from: name),
                    colorHex: "#748695"
                ))
            }
        }
        FeatureStore.customCategories = customCategories

        var customAccounts = UserDefaults.standard.stringArray(forKey: "customAccounts") ?? []
        for name in preview.newAccounts where !customAccounts.contains(name) {
            customAccounts.append(name)
        }
        UserDefaults.standard.set(customAccounts, forKey: "customAccounts")

        // Round8：匯入當刻再查一次現有指紋。preview 係揀檔嗰陣計嘅，
        // 之後先確認（或者唔小心確認兩次）唔可以重複入帳。
        let existing = (try? context.fetch(FetchDescriptor<LedgerTransaction>())) ?? []
        var seen = Set(existing.map { $0.fingerprint })
        var inserted = 0
        for row in preview.freshRows {
            if seen.contains(row.fingerprint)
                || (!row.legacyFingerprint.isEmpty && seen.contains(row.legacyFingerprint)) {
                continue
            }
            seen.insert(row.fingerprint)
            if !row.legacyFingerprint.isEmpty {
                seen.insert(row.legacyFingerprint)
            }
            let resolved = resolveCategory(row: row, choices: choices)
            let transaction = LedgerTransaction(
                createdAt: row.date,
                amountMinor: row.amountMinor,
                currencyCode: row.currencyCode,
                direction: row.direction,
                merchant: row.merchant,
                category: resolved.category,
                fingerprint: row.fingerprint,
                source: .csvImport,
                status: .confirmed,
                accountName: row.accountName,
                note: row.note
            )
            transaction.hkdMinor = row.hkdMinor
            transaction.destinationAccount = row.destinationAccount
            transaction.ledgerName = ledgerName
            transaction.customCategoryName = resolved.customName
            context.insert(transaction)
            inserted += 1
        }
        do {
            try context.save()
        } catch {
            // Round21：儲存失敗回 -1（唔係 0——0 係全重複），
            // rollback 已 insert 交易，UI 要出儲存失敗訊息，
            // 唔好報「新增 0 筆」令人以為匯入咗。
            context.rollback()
            return -1
        }
        return inserted
    }

    /// 分類解析：轉賬固定其他＋自訂名轉賬；飲食→餐飲；已知分類照用；
    /// 用戶揀加新分類就用自訂名；對應就用揀咗嘅現有分類。
    static func resolveCategory(
        row: ChingCSVRow,
        choices: [String: CategoryChoice]
    ) -> (category: ExpenseCategory, customName: String) {
        if row.direction == .transfer {
            return (.other, "轉賬")
        }
        let name = row.categoryName
        if name.isEmpty {
            return (.other, "")
        }
        if let mapped = autoMap[name], let category = ExpenseCategory(rawValue: mapped) {
            return (category, "")
        }
        if let category = ExpenseCategory(rawValue: name) {
            return (category, "")
        }
        if FeatureStore.customCategories.contains(where: { $0.name == name }) {
            return (.other, name)
        }
        switch choices[name] {
        case .addNew:
            return (.other, name)
        case .mapTo(let target):
            if let category = ExpenseCategory(rawValue: target) {
                return (category, "")
            }
            return (.other, target)
        case nil:
            // 用戶未揀（唔應該發生，UI 會俾預設）：跟建議對應，冇建議就其他。
            if let suggested = suggestedMap[name], let category = ExpenseCategory(rawValue: suggested) {
                return (category, "")
            }
            return (.other, "")
        }
    }

    static func emojiIcon(from name: String) -> String {
        for character in name where character.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) {
            return String(character)
        }
        return "🐾"
    }

    /// 金額文字 → minor units（JPY／KRW 冇小數，THB 同其餘兩位）。支援千分位逗號。
    static func minorUnits(_ text: String, currencyCode: String) -> Int? {
        let cleaned = text.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) else {
            return nil
        }
        let code = currencyCode.uppercased()
        let exponent = (code == "JPY" || code == "KRW") ? 0 : 2
        var scaled = value
        for _ in 0..<exponent { scaled *= 10 }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        // 超出 Int 範圍嘅金額 intValue 會溢出亂值，寧願跳過嗰行。
        guard rounded > 0, rounded <= Decimal(Int.max) else { return nil }
        let result = NSDecimalNumber(decimal: rounded).intValue
        return result > 0 ? result : nil
    }

    static func parseDate(_ text: String) -> Date? {
        let formats = ["yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
            formatter.dateFormat = format
            if let date = formatter.date(from: text.trimmingCharacters(in: .whitespaces)) {
                return date
            }
        }
        return nil
    }

    /// CSV 一行解析：引號內逗號唔切、"" 轉義、BOM 喺 parse() 已剝。
    static func splitCSVLine(_ line: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            if character == "\"" {
                let next = line.index(after: index)
                if inQuotes && next < line.endIndex && line[next] == "\"" {
                    current.append("\"")
                    index = line.index(after: next)
                    continue
                }
                inQuotes.toggle()
                index = next
                continue
            }
            if character == "," && !inQuotes {
                fields.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                index = line.index(after: index)
                continue
            }
            current.append(character)
            index = line.index(after: index)
        }
        fields.append(current.trimmingCharacters(in: .whitespaces))
        return fields
    }
}

// MARK: - 匯入預覽畫面

struct ChingCSVImportPreviewView: View {
    var preview: ChingCSVPreview
    var onConfirm: ([String: ChingCSVImporter.CategoryChoice]) -> Void
    var onCancel: () -> Void

    @AppStorage("appLanguage") private var appLanguage = "system"
    @State private var choices: [String: ChingCSVImporter.CategoryChoice] = [:]

    private func t(_ zh: String, _ en: String) -> String {
        AppLanguage.text(zh, en, code: appLanguage)
    }

    private var existingCategoryNames: [String] {
        ExpenseCategory.allCases.map { $0.rawValue }
            + FeatureStore.customCategories.map { $0.name }
    }

    private var summaryText: String {
        var text = t("共 ", "Total ") + String(preview.freshRows.count)
        text += t(" 筆新交易（支出 ", " new transactions (expense ") + String(preview.expenseCount)
        text += t("、收入 ", ", income ") + String(preview.incomeCount)
        text += t("、轉賬 ", ", transfer ") + String(preview.transferCount) + t("）", ")")
        return text
    }

    @ViewBuilder
    private var summarySection: some View {
        Section(t("預覽", "Preview")) {
            Text(summaryText)
            if preview.duplicateCount > 0 {
                Text(t("重複 ", "Duplicates skipped: ") + String(preview.duplicateCount) + t(" 筆會跳過", ""))
                    .foregroundStyle(Theme.secondaryText)
            }
            if let from = preview.fromDate, let to = preview.toDate {
                Text(t("日期：", "Dates: ") + Self.dateText(from) + " → " + Self.dateText(to))
            }
            Text(t("戶口：", "Accounts: ") + preview.accounts.joined(separator: "、"))
            if !preview.newAccounts.isEmpty {
                Text(t("會新增戶口：", "New accounts: ") + preview.newAccounts.joined(separator: "、"))
                    .foregroundStyle(Theme.secondaryText)
            }
            Text(t("飲食會自動對應去餐飲。", "飲食 auto-maps to 餐飲."))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .listRowBackground(Theme.card)
    }

    @ViewBuilder
    private var unmatchedSection: some View {
        if !preview.unmatchedCategories.isEmpty {
            Section(t("呢啲分類 Meowneys 冇，點處理？", "These categories don't exist in Meowneys — what to do?")) {
                ForEach(preview.unmatchedCategories, id: \.name) { item in
                    categoryChoiceRow(item)
                }
            }
            .listRowBackground(Theme.card)
        }
    }

    @ViewBuilder
    private func categoryChoiceRow(_ item: (name: String, count: Int)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.name + t("（", " (") + String(item.count) + t(" 筆）", " transactions)"))
                .font(.headline)
            Picker(t("處理方式", "Action"), selection: choiceBinding(for: item.name)) {
                Text(t("加做新分類", "Add as new category")).tag("new")
                Text(t("對應去現有分類", "Map to existing category")).tag("map")
            }
            .pickerStyle(.segmented)
            if case .mapTo = choices[item.name] {
                Picker(t("對應去", "Map to"), selection: mapTargetBinding(for: item.name)) {
                    ForEach(existingCategoryNames, id: \.self) { name in
                        Text(DisplayNames.localized(name)).tag(name)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var actionSection: some View {
        Section {
            Button(t("確認匯入", "Confirm import")) {
                onConfirm(choices)
            }
            .fontWeight(.semibold)
            .disabled(preview.freshRows.isEmpty)
            Button(t("取消", "Cancel"), role: .cancel) {
                onCancel()
            }
        }
        .listRowBackground(Theme.card)
    }

    var body: some View {
        NavigationStack {
            List {
                summarySection
                unmatchedSection
                actionSection
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(t("匯入預覽", "Import preview"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                for item in preview.unmatchedCategories where choices[item.name] == nil {
                    let suggested = ChingCSVImporter.suggestedMap[item.name] ?? "購物"
                    choices[item.name] = .mapTo(suggested)
                }
            }
        }
        .keyboardDismissable()
    }

    private func choiceBinding(for name: String) -> Binding<String> {
        Binding(
            get: {
                if case .addNew = choices[name] { return "new" }
                return "map"
            },
            set: { value in
                if value == "new" {
                    choices[name] = .addNew
                } else {
                    let suggested = ChingCSVImporter.suggestedMap[name] ?? "購物"
                    choices[name] = .mapTo(suggested)
                }
            }
        )
    }

    private func mapTargetBinding(for name: String) -> Binding<String> {
        Binding(
            get: {
                if case .mapTo(let target) = choices[name] { return target }
                return ChingCSVImporter.suggestedMap[name] ?? "購物"
            },
            set: { value in
                choices[name] = .mapTo(value)
            }
        )
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
