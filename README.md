# 自動記帳 AutoLedgerHK（iOS v4.1）

一個原生 iOS app：用 iOS「捷徑」嘅**訊息自動化**，喺收到銀行 SMS 嗰陣自動解析金額、商戶同分類，記入帳本。唔使手打，唔使連銀行戶口，資料只儲喺你部 iPhone。

> ⚠️ 誠實講明：呢個 MVP 係喺冇 Xcode 嘅環境寫嘅，**未經編譯同實機測試**。第一次用 GitHub Actions build 嗰陣，可能會彈出少量編譯錯誤要修正——睇 Actions log 就知邊度出事，唔使估。

---

## 點運作

```text
銀行 SMS
  → iPhone「訊息」app 收到
  → 「捷徑」個人自動化（訊息觸發，立即執行）
  → 本 app 嘅 App Intent「匯入銀行訊息」（背景執行，唔彈開 app）
  → BankMessageParser 解析：金額／貨幣／方向／商戶／分類／卡尾號
  → 用訊息指紋（SHA256）去重
  → 寫入 SwiftData（本機資料庫）
  → 入「待確認交易」隊列，你撳 ✓（快速新增）或者編輯後儲存，先正式入帳
  → 開 app 見到帳目／統計／AI 洞察／戶口／設定五個分頁
```

重點限制先講明：

- **只處理設定好之後新收到嘅訊息**。iOS 唔俾 app 掃你成個訊息收件箱，舊交易唔會自動補入。
- **銀行 app 嘅 push 通知唔等於 SMS**。呢個自動化只睇到「訊息」app 入面嘅訊息。如果銀行只出 push、唔出 SMS，呢條路行唔通，要另外諗（例如 Apple Pay 嘅 Wallet 自動化）。
- Parser 係**通用香港格式**版本，未按你嗰間銀行嘅訊息格式微調。自動匯入嘅交易一律先入「待確認」隊列，唔會計入總額／統計；你確認之後先正式入帳，唔會靜靜雞入錯數扮冇事。

## v2 功能

深色綠主題，五個分頁：

- **帳目**：月份切換、搜尋、每日／日曆／預算／備註／訂閱子分頁、收入支出總計、待確認交易卡（略過／編輯／快速新增）、按日分組列表、浮動 + 新增。
- **待確認 sheet**：顯示來源、商戶、金額、時間、戶口同分類 chip、原始訊息；略過／編輯／✓ 快速新增。
- **編輯／新增**：收入／支出／轉帳、日期、金額＋貨幣、分類格、戶口、說明、備註，大儲存掣跟類型變色。
- **日曆**：每月格仔顯示每日支出，今日綠色高亮。**預算**：每月預算（UserDefaults）＋進度。**備註**：每月備註（UserDefaults）。**訂閱**：分類為「訂閱」嘅交易列表。
- **統計**：月份切換、支出／收入切換、最近 6 個月分類堆疊棒形圖、分類金額＋百分比＋進度條。
- **AI**：本機消費洞察（同上個月比較、最大分類、儲蓄率、預算用量），唔上網、唔使 API key。
- **戶口**：淨資產／資產／負債卡，戶口結餘由已確認港幣交易推算，可新增戶口名。
- **設定**：捷徑設定指南、貼上訊息測試、分類、定期交易、CSV 匯出、關於。

戶口推斷：八達通／Octopus → 八達通、Mox → 信用卡、WeChat／微信 → WeChat Pay、信用卡 → 信用卡、銀行／戶口 → 銀行，否則現金。

## v3 新增：一鍵設定自動記帳捷徑

- 新 App Intent「記錄交易」：參數全部可選（金額／商戶／卡或票證／名稱／App／Title／Subtitle／Body／日期），俾「通知」自動化（Body = 內文、Title = 標題、App = App）同「錢包點卡」自動化（金額 = 數量、商戶 = 商戶、卡或票證 = 卡或票證）呼叫。優先解析通知文字，解析唔到先用金額欄位直接入帳；一律入待確認隊列。舊「匯入銀行訊息」intent 保留，訊息自動化唔使改。
- 設定分頁加綠色「一鍵設定自動記帳捷徑」按鈕：撳入去有開啟捷徑 App 按鈕（`shortcuts://`）同通知／錢包點卡兩種自動化嘅逐步教學。iOS 唔俾 app 直接建立自動化，所以最後幾下要喺捷徑 App 入面完成。
- 覆蓋安裝（同一 Bundle ID）會保留原有帳目資料。

---

## v4.1 新增

- 入帳彈本地通知（轉賬特別提醒「轉賬，請確認」）；重複合併加強（Mox + 八達通同一筆合併）；八達通增值判做轉賬，唔計支出
- 完整版捷徑 bundle 入 app（base64 內嵌 ShortcutData.b64），設定一撳加入
- 修「查看全部」待確認 sheet 唔一致 bug；日曆撳日期跳返每日；預算頁加每日可用金額、付款方式分拆、每日趨勢圖
- 交易自訂 tag（多 tag、自由新增）；分類可編輯（emoji 格 + 中文色板 + 即時預覽）；定期交易可新增（每日/每週/每月）
- 語音確認掣改底部大綠色掣；收據 OCR 總計優先、認中文幣別同日期時間
- 商戶規則頁、卡尾號 → 戶口對應、匯出日期範圍 + 預覽、隱藏結餘/貨幣/語言/超支開關、AI 洞察卡 + 建議問題、轉賬編輯加 tag + 收據相片

## v4 新增（全部功能）

分類學習、戶口期初結餘、備份/還原/檔案共享帳本、收據 OCR、定期自動產生、預算/異常本機通知、Widget、Face ID、搜尋篩選、AI 對話 A+C（本機問答 + Apple Intelligence，唔上傳）、多貨幣換算（免費匯率+離線 fallback）、Apple Watch app、自動確認規則、重複合併、退款配對、信用卡還款提醒、回贈追蹤、AA 分帳、現金流預測、儲蓄目標、語音入帳、自訂分類、多帳本、月結單 CSV/PDF 匯入。

限制老實講：Widget 數據要證書 profile 授權 App Group 先讀到；Watch app 要 iPhone+Watch 組合證書先裝到；CloudKit 共享喺證書簽名下用唔到，改用備份檔共享合併；Apple Intelligence 要 iOS 26 SDK build + 支援機型，唔支援自動 fallback 本機問答。

## 路線一（主推）：Windows + GitHub Actions + 免費 Apple ID 側載

你有 Windows、冇 Mac，呢條係最平嘅試玩路線：用 GitHub 嘅 Mac 雲端機幫你 build，你喺 Windows 側載入 iPhone。全程免費（GitHub 用量見下面注意）。

### 第一步：將專案放上 GitHub

1. 喺 GitHub 開一個新 repo（**private 都得**）。
2. 將 zip 解壓後嘅**全部內容直接放喺 repo 根目錄**（包括 `.github` 資料夾）再 push 上去 `main` 分支。repo 根目錄應該直接見到 `project.yml`、`AutoLedgerHK/` 同 `.github/`；唔好再包多一層 `auto-ledger-ios/` 資料夾，否則 GitHub 搵唔到 workflow，唔會自動 build。
   - 用 GitHub Desktop 或者 git 指令都得。記得 `.github/workflows/build-ipa.yml` 要一齊上傳，冇咗佢就唔會自動 build。
3. 去 repo 嘅 **Actions** 分頁。如果 GitHub 問你係咪啟用 workflows，撳啟用。
4. Push 去 `main` 會自動觸發 build；或者喺 Actions 分頁揀 **Build unsigned IPA → Run workflow** 手動觸發。

> 💰 **費用注意**：macOS runner 喺 **public repo** 用標準 runner 一般免費；**private repo** 會消耗／收費 macOS 分鐘（macOS 分鐘嘅計法同 Linux 唔同，貴好多）。定價隨時會變，**用之前請去 GitHub 官方 pricing 頁面查清楚你帳戶嘅額度同收費**，唔好靠呢份 README 嘅講法。唔想俾錢又唔介意公開程式碼嘅話，public repo 係一條路——但記住，公開嘅係程式碼，唔好將任何個人資料、銀行訊息範例 commit 入去。

### 第二步：下載 unsigned IPA

1. 等 Actions 入面 **Build unsigned IPA** job 完成（綠剔）。
2. 喺嗰次 run 嘅頁面底部 **Artifacts** 下載 `AutoLedgerHK-unsigned-ipa`，解壓得到 `AutoLedgerHK-unsigned.ipa`。
3. 另一個 **Unit tests** job 係獨立行嘅，佢失敗唔會阻住 IPA 產出；但如果佢紅咗，即係 parser 測試唔過，要睇 log 跟進，唔好照裝唔理。

> 「Unsigned」即係未簽名，**唔可以直接撳嚟安裝**。下一步嘅側載工具會用你嘅免費 Apple ID 幫佢簽名。

### 第三步：喺 Windows 側載入 iPhone（二揀一）

#### 選項 A：AltStore Classic（AltServer for Windows）

1. 喺 Windows 安裝 iTunes 同 iCloud（要用 Apple 官網版本，唔好用 Microsoft Store 版，AltServer 官方文件有講明）。
2. 去 **AltStore 官方網站 altstore.io** 下載 AltServer for Windows 並安裝。
3. iPhone 用 USB 線連接 Windows，喺 iPhone 撳「信任」。
4. 喺 Windows 系統匣撳 AltServer 圖示 → **Install AltStore** → 揀你部 iPhone → 輸入 Apple ID 同密碼（開咗雙重認證嘅話跟指示入驗證碼）。
5. iPhone 主畫面會出現 AltStore。跟下面「信任開發者 + 開 Developer Mode」做完之後，開 AltStore → My Apps → 左上角「＋」→ 揀 `AutoLedgerHK-unsigned.ipa` 安裝。

#### 選項 B：Sideloadly

1. 喺 Windows 安裝 iTunes（Sideloadly 需要 Apple 嘅驅動／元件）。
2. 去 **Sideloadly 官方網站 sideloadly.io** 下載 Windows 版並安裝。
3. iPhone 用 USB 線連接，開 Sideloadly，揀裝置，將 `AutoLedgerHK-unsigned.ipa` 拖入去，輸入 Apple ID，撳 Start。
4. 跟下面「信任開發者 + 開 Developer Mode」做完，先開 app。

> 🔐 **安全警告**：Apple ID 密碼**只可以**入喺 Apple 官方介面，或者你自己由官方網站下載嘅 AltStore／Sideloadly app 入面。**切勿**將 Apple ID 密碼入去任何來歷不明嘅網站、所謂「免費簽名」網頁或者陌生人俾嘅連結。呢類網站好多係釣魚，入咗即係將成個 Apple 帳戶送俾人。

### 第四步：信任開發者 + 開 Developer Mode（iPhone 上做一次）

1. **信任**：iPhone「設定 → 一般 → VPN 與裝置管理」，撳你 Apple ID 嗰個開發者項目 → 「信任」。
2. **Developer Mode**（iOS 16 或以上側載通常需要）：「設定 → 私隱與保安 → 開發者模式」→ 開啟 → 跟指示重新開機 → 開機後確認開啟。

### 免費 Apple ID 嘅限制（要有心理準備）

- **7 日到期**：免費簽名嘅 app 每 7 日要重新簽名／refresh，唔係就會開唔到。
  - AltStore：如果 Windows 開住 AltServer、iPhone 同 Windows 喺同一個 Wi-Fi，AltStore 可以喺背景自動 refresh；唔得嘅話開 AltStore 手動 refresh。
  - Sideloadly：要再用 USB 線連 Windows 重新側載一次。
  - **唔好刪除 app 再重裝**，刪除會連 SwiftData 資料一齊冇晒。Refresh／覆蓋安裝（同一個 bundle ID）一般會保留資料，但都建議定期用 app 入面嘅「匯出 CSV」備份。
- **最多同時 3 個側載 app**（免費帳戶限制，AltStore 本身都佔一個位）。
- Bundle ID 而家係佔位用嘅 `com.wong.autoledger`。如果側載工具話 bundle ID 有衝突，改 `project.yml` 入面嘅 `PRODUCT_BUNDLE_IDENTIFIER` 做一個獨一無二嘅值（例如加啲隨機字尾），再 push 重新 build。**改咗 bundle ID 就等於另一個 app，舊資料唔會跟過去**，所以最好一開始就定好。

---

## 路線二（升級）：Apple Developer Program + TestFlight

玩得耐、唔想每 7 日 refresh 嘅話，可以考慮付費升級：

- 加入 **Apple Developer Program**（約 **US$99／年**，以 Apple 官方定價為準）。
- 用 GitHub Actions 或者 Codemagic 配合你嘅簽名憑證／provisioning profile 做正式簽名 build，上傳去 **TestFlight**。
- TestFlight 版本有效期長好多（一般 90 日），唔使每星期 refresh，亦可以派俾其他人試。
- 之後想上 App Store 都係同一條路。

呢條路要處理憑證同密鑰，設定複雜啲，建議免費路線試順咗、parser 調啱咗先再升級。

## 路線三（後備）：有 Mac 嘅話

如果之後借到／買咗 Mac：

```bash
brew install xcodegen   # 如果未裝
xcodegen generate
open AutoLedgerHK.xcodeproj
```

喺 Xcode 揀你部 iPhone 做 destination，Signing & Capabilities 揀你嘅 Personal Team（免費 Apple ID 都得，一樣係 7 日限制），撳 Run 就裝到。

### 冇 XcodeGen 嘅手動建立方法

1. Xcode → File → New → Project → iOS App。
2. Product Name 填 `AutoLedgerHK`，Interface 揀 SwiftUI，Storage 揀 SwiftData，語言 Swift。
3. Bundle Identifier 填 `com.wong.autoledger`，Deployment Target 揀 iOS 17.0，Display Name 填「自動記帳」。
4. 刪走範本自動生成嘅 `ContentView.swift` 同 app 入口檔案，將本專案 `AutoLedgerHK/` 入面 5 個 `.swift` 檔案拖入專案（勾選 Copy items if needed 同加入 app target）。
5. File → New → Target → Unit Testing Bundle，命名 `AutoLedgerHKTests`，將 `AutoLedgerHKTests/BankMessageParserTests.swift` 拖入去。
6. 揀 Personal Team 簽名，Run 去你部 iPhone。

---

## 設定「捷徑」自動化（裝好 app 之後做一次）

1. 開 iPhone 內置「捷徑」app，去底部「自動化」分頁。
2. 撳右上角「＋」，揀「訊息」。
3. **寄件人**揀你銀行發訊息嘅號碼／名稱；或者喺「訊息包含」填一個交易訊息先有嘅字眼（例如「簽賬」或者卡尾號）。兩個條件同時設定嘅話，要同時符合先觸發。
4. 揀「**立即執行**」，唔好揀「執行前詢問」，咁先會全自動、唔使每次撳確認。
5. 撳「下一步」→「新增空白捷徑」，搜尋並加入本 app 嘅「**匯入銀行訊息**」動作。
6. 撳動作入面嘅「訊息內容」欄位，揀「**捷徑輸入**」（Shortcut Input）。**呢步最重要**——唔揀嘅話，動作收到嘅係空白，乜都記唔到。
7. （可選）「寄件人」欄位可以填銀行名稱，方便日後分辨。
8. 完成儲存。之後每次收到符合條件嘅銀行訊息，就會自動記帳，唔會彈開 app。

### 點測試

唔使等真 SMS：開 app 去「**匯入測試**」分頁，貼一條銀行訊息入去，即刻知 parser 抽唔抽得啱。入面有幾個合成範例可以一撳填入試玩。

---

## Parser 做到啲乜

- **忽略**驗證碼／OTP、推廣訊息、純結餘通知。
- **金額 + 貨幣**：HKD／HK$／$／港幣、USD、JPY、CNY／RMB、EUR、GBP；金額以 minor units（分）儲存，冇浮點誤差。
- **避開結餘金額**：同一條訊息有交易金額又有結餘嗰陣，優先揀「簽賬／消費／付款／扣賬」等關鍵字附近嘅金額，避開「結餘／可用額度」後面嘅數。
- **方向**：分辨支出 vs 收入／退款（存入、入賬、收到、退款、credited、refund…）。
- **商戶**：用「於…簽賬」「商戶：…」「at …」等格式抽取，抽唔到就用已知商戶名後備，再唔得就標「未知商戶」+ 待確認。
- **分類**：餐飲、交通（MTR／港鐵／八達通…）、超市（百佳／惠康…）、購物、娛樂、醫療、家居水電、其他。
- **卡尾號**抽取、**去重**（SHA256 指紋，同一條訊息唔會入兩次）。
- **待確認標記**：商戶不明、方向不明、貨幣有歧義（¥／元）、多個相近金額等情況會標記，等你人手核對。

## 私隱

- **冇網絡請求、冇 analytics、冇第三方 SDK**，全部喺部機入面處理。
- 原始訊息會儲喺本機 SwiftData，方便你核對同微調 parser；唔想儲嘅話，改 `Models.swift` 入面 `TransactionImporter` 傳 `rawMessage: nil` 就得。
- 驗證碼訊息會被忽略，唔會入帳。
- 匯出 CSV 係經 iOS 分享表，由你決定分享去邊。

## 專案結構

```text
auto-ledger-ios/
├── .github/workflows/build-ipa.yml   # GitHub Actions：測試 + build unsigned IPA
├── project.yml                       # XcodeGen 專案定義
├── README.md
├── AutoLedgerHK/
│   ├── AutoLedgerHKApp.swift         # App 入口
│   ├── ContentView.swift             # 總覽／交易／匯入測試／設定指南 UI
│   ├── Models.swift                  # SwiftData 模型 + 共用 store + 匯入去重
│   ├── BankMessageParser.swift       # 銀行訊息 parser（純 Swift，可單元測試）
│   └── ImportBankMessageIntent.swift # App Intent（俾捷徑自動化呼叫）
└── AutoLedgerHKTests/
    └── BankMessageParserTests.swift  # Parser 單元測試（合成範例）
```

技術規格：SwiftUI + SwiftData、iOS 17+、Swift 5.9、零第三方依賴。

## 下一步需要你提供嘅資料（用嚟調準 parser）

而家 parser 係通用版，要調到啱你間銀行，需要：

1. **邊間銀行／錢包**（例如邊間銀行、PayMe、AlipayHK…），同埋交易通知係 **SMS 定 app push**。
2. **寄件人名稱／號碼**（自動化篩選要用）。
3. **2–3 條真實格式嘅訊息範例**：最好有一條支出、一條收入／退款。**貼之前遮住卡號（留尾 4 位就夠）、結餘、姓名同任何個人資料**，金額同商戶名可以改做假數，格式唔好改。
4. 你部 iPhone 嘅 **iOS 版本**（設定 → 一般 → 關於本機）。

有咗範例之後，就可以按你間銀行嘅格式加專用規則，並加返對應嘅單元測試。

## 之後可以加嘅功能（未做）

- 待確認交易嘅編輯／修正介面（而家只可以刪除重入）。
- Apple Pay Wallet 自動化（拍卡交易）。
- 每月預算同超支提醒。
- iCloud 同步（要付費開發者帳戶先用到 CloudKit 正式環境）。
- 按銀行嘅專用 parser 規則。

<!-- v3 build retrigger: runner capacity retry -->

## v4.1.1

- 修「查看全部」：sheet 用同主頁同一個 live 待確認 list，唔改 status、唔刪紀錄
- 垃圾桶：設定 → 已刪除待確認，刪咗嘅待確認交易 keep 3 日，可還原，過期自動永久刪除
- 收據 OCR：金額只認標籤後面嘅數字（轉賬金額／總計／合共），參考編號等長數字唔再誤認；見到轉賬／收款人判做轉賬

<!-- v4.1.1 build retrigger -->
