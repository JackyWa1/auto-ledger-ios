# 雙貓莊園 Tripo Manor prototype

Moonhaven Manor 質感嘅雙貓小屋 web 原型：哥德莊園大廳、雙樓梯+畫廊、
議事長桌、壁爐休息區、紅梳化、圖書館、留聲機，兩隻 Tripo 生成嘅
暹羅貓（哥哥藍重點／妹妹海豹重點）喺入面行嚟行去。

## 開法
唔好直接開 file://（GLB 載入會俾瀏覽器擋）。喺呢個資料夾行：
`python3 -m http.server 8765`，再開 http://localhost:8765/
上載去 GitHub Pages 之類嘅靜態 hosting 亦得，成個資料夾原樣搬。

## 玩法
- 撳哥哥／妹妹掣（或直接撳隻貓）揀貓，撳地板佢就行過去（金圈標記）
- 拖曳轉鏡頭、雙指／滾輪縮放
- 底部選單 9 個掣去各區（大廳／壁爐／梳化／貓樹／圖書館／留聲機／
  餵食／雙貓／設定），貓會自己行過去，到咗有互動掣：
  壁爐取暖／跳上梳化瞓／坐低睇書／播留聲機（有音樂盒聲+音符）／
  磨爪跳棲木／食糧飲水
- 亦可以直接撳場景入面嘅貓樹、餵食站、藤籃貓床，貓會行過去互動
- 唔理佢哋會自己周圍行、坐、瞓、去各區玩（包括自己去食嘢、磨爪、
  跳入藤籃瞓）
- 第一次撳畫面之後有環境聲：壁爐柴火噼啪聲+低沉房間底噪
  （WebAudio 程序生成，冇外部音檔；播留聲機時自動收細）
- 設定：場景標籤、音樂及環境聲、自由活動開關

## 技術
- Three.js（MIT licence，vendor/ 內置，唔使 CDN）；場景 code 幾何+PBR 材質+Poly Haven CC0 貼圖／模型+
  公有領域油畫，暖色燭光+壁爐火光+陰影
- 貓模型：Tripo H2.5 生成 GLB，`skin_cats.py` 手動綁四足骨
  （hips/spine/chest/neck/head/tail×2/四腳 upper+shin，距離權重），
  Three.js 程序動畫：對角步態行路、搖尾、擰頭、坐、瞓、呼吸
- 貼圖已壓縮（貓面貼圖保留，道具 basecolor ≤768、其餘 ≤512）；
  全部 GLB 做咗 KHR_mesh_quantization，克隆傢俬（餐椅／搖椅／書櫃／
  半身像）再做 QEM 減面。成頁首次載入約 6.58MB（模型 4.22MB +
  Three.js vendor 1.42MB + 貼圖 0.84MB + index 約 100KB）

## 已知缺陷
- 手動綁骨唔係專業 rig：坐／瞓姿勢係近似，腳掌偶爾穿地少少；
  妹妹原模型身體有啲彎，行路時輕微側身
- 鬚係 Tripo 生成嘅幾何絲，近睇粗糙
- 壁爐／留聲機／紅梳化係 Tripo 模型；主要家俬係 Poly Haven CC0 模型；
  樓梯／議事長桌／畫廊／貓樹等建築同貓用品係 code 砌幾何+PBR 貼圖，
  質感同模型道具仍有少少落差
- 瞓覺時眼睛係貼圖烘焙嘅，唔會合埋
- 未喺真 iPhone Duo 試過（只係 headless Chrome 多種尺寸截圖+
  模擬撳掣測試；真機觸控／效能／安全區未驗證）

## 資源來源 / Credits（v2 視覺升級，2026-12-13）
Poly Haven（https://polyhaven.com）CC0 貼圖，經官方 API 下載 1K 版，
本地縮到 1024/512/256 並壓縮，存放 `textures/`：
- Dark Wooden Planks — https://polyhaven.com/a/dark_wooden_planks — CC0（地板，色調調暖）
- Dark Paneled Wood — https://polyhaven.com/a/dark_paneled_wood — CC0（牆板）
- Velour Velvet — https://polyhaven.com/a/velour_velvet — CC0（地毯底紋加工+金邊、紅椅）
- Marble 01 — https://polyhaven.com/a/marble_01 — CC0（柱）
- Brown Leather — https://polyhaven.com/a/brown_leather — CC0（椅背、桌面）
- Wooden Panels — https://polyhaven.com/a/wooden_panels — CC0（木傢俬）
Poly Haven 授權頁：https://polyhaven.com/license（全部資產 CC0，商用免署名）。
貓同壁爐/留聲機/梳化模型：Tripo 生成（見上）。其餘場景、畫像、
環境反射、光池、吊燈：程序生成。ambientCG 今次冇用到。

## 資源來源 / Credits（v3，2026-12-13）
Poly Haven CC0 模型（經官方 API 下載 glTF 1K，本地縮貼圖 ≤512 並打包 GLB，
存放 `models/`；授權頁 https://polyhaven.com/license ，全部 CC0）：
- Wooden Bookshelf Worn — https://polyhaven.com/a/wooden_bookshelf_worn — CC0（圖書館書櫃）
- Dining Chair 02 — https://polyhaven.com/a/dining_chair_02 — CC0（議事長桌椅）
- Rockingchair 01 — https://polyhaven.com/a/Rockingchair_01 — CC0（壁爐／圖書館搖椅）
- Side Table 01 — https://polyhaven.com/a/side_table_01 — CC0（茶几／邊桌）
- Ornate Mirror 01 — https://polyhaven.com/a/ornate_mirror_01 — CC0（左牆鏡）
- Marble Bust 01 — https://polyhaven.com/a/marble_bust_01 — CC0（樓梯旁半身像）
妹妹貼圖本地調色：橙色身體改暖奶油色，保留深啡海豹重點。
現有模型 normal 貼圖縮至 512 JPEG 減重。

## 資源來源 / Credits（v4，2026-12-13）
Poly Haven CC0 模型（經官方 API 下載 glTF 1K，本地縮貼圖 diff ≤512／normal ≤256、
移除 ARM 貼圖改用 roughness 數值、打包 GLB，存放 `models/`；
授權頁 https://polyhaven.com/license ，全部 CC0）：
- Vintage Grandfather Clock 01 — https://polyhaven.com/a/vintage_grandfather_clock_01 — CC0（左牆古董大鐘）
- Fern 02 — https://polyhaven.com/a/fern_02 — CC0（黃銅盆蕨類，取代 code 綠波波植物；只保留一個變體幾何）
- Concrete Cat Statue — https://polyhaven.com/a/concrete_cat_statue — CC0（前角石貓像一對，取代 code 鎧甲）
Tripo 道具（壁爐／留聲機／梳化）basecolor 縮至 768、RM 貼圖縮至 512；兩隻貓 RM 縮至 512（面貼圖不變）減重。

## 資源來源 / Credits（v5，2026-12-13）
牆上畫像換成真・公有領域油畫（Wikimedia Commons 下載，每幅已喺 Commons
檔案頁/API 核實 LicenseShortName = Public domain；PD-art：二維公有領域
作品嘅忠實複製。本地按畫框比例裁切、縮至 512px 闊 JPEG，存放 `textures/`）：
- Portrait of a Woman with a Cat（c.1540–1550），傳 Ambrosius Benson（c.1495–1550）
  — https://commons.wikimedia.org/wiki/File:Ambrosius_Benson_-_Portrait_of_a_Woman_with_Cat.jpg
  — Public domain（作者逝世逾 470 年）（後牆中央大畫 `paint-benson.jpg`）
- A Boy and a Girl with a Guinea-Pig and a Kitten（c.1680–1722），Adriaen van der Werff（1659–1722）
  — https://commons.wikimedia.org/wiki/File:Adriaen_van_der_Werff_(Kralingen_1659-Rotterdam_1722)_-_A_Boy_and_a_Girl_with_a_Guinea-Pig_and_a_Kitten_-_RCIN_404625_-_Royal_Collection.jpg
  — Public domain（作者逝世逾 300 年）（後牆左 `paint-werff.jpg`）
- Julie Manet with Cat（1887），Pierre-Auguste Renoir（1841–1919）
  — https://commons.wikimedia.org/wiki/File:Auguste_Renoir_-_Julie_Manet_with_Cat.jpg
  — Public domain（作者逝世逾 100 年）（後牆右 `paint-renoir.jpg`，本地略調暗以融入燭光）
- The Maine Coon（1894，簽名 Henriette Ronner /94），Henriëtte Ronner-Knip（1821–1909）
  — https://commons.wikimedia.org/wiki/File:Henriette_ronner-knip_the_maine_coon.jpg
  — Public domain（作者逝世逾 110 年）（左牆 `paint-ronner.jpg`）
- Wilhelmine mit Katze Mizelonde（1912），Lovis Corinth（1858–1925）
  — https://commons.wikimedia.org/wiki/File:Lovis_Corinth_Tochter_Wilhelmine_mit_Katze_Mizelonde_1912.jpg
  — Public domain（PD-old-auto-expired，作者逝世逾 100 年）（壁爐上 `paint-corinth.jpg`）
地毯紋理 `carpet-diff.jpg` 紅色底紋本地加深（保留金紋），材質 sheen 調暗，
避免高身畫面地毯變亮粉紅。留聲機喇叭以 vertex colour 只染上半部黃銅色
（單一 Tripo mesh/material），櫃身保留木色。

## v7（2026-12-13）：貓咪身份道具 + 減重
- 新增貓用品，令莊園讀得出係貓屋：貓樹角落（劍麻抓柱×2、貓窩屋仔連拱門、
  絲絨棲台×2、吊住嘅毛線球會搖）、壁爐兩邊藤籃貓床連絲絨墊（貓會自己
  跳入去瞓）、右牆餵食站（陶瓷糧盆+水盆連金邊綠墊）、大廳地下毛線球
  連鬆線同玩具老鼠。除藤籃外全部程序幾何+PBR 材質（劍麻/毛線程序貼圖）。
- 藤籃貓床：Poly Haven Wicker Basket 02 — https://polyhaven.com/a/wicker_basket_02
  — CC0（授權頁 https://polyhaven.com/license）；經官方 API 下載 glTF 1K，
  只保留籃身（棄籃蓋）、diff 縮 512／normal 縮 256、移除 ARM 改 roughness
  數值、打包 `models/cat-basket.glb`。Kenney/Quaternius/KayKit 目錄查過，
  冇合適貓用品（低模風格亦同場景唔夾），故其餘道具程序製作。
- 減重：全部 GLB 做 KHR_mesh_quantization（POSITION→int16 normalized 並以
  node scale/translation 補償，綁骨貓保留 float POSITION；NORMAL→int16、
  UV→uint16、WEIGHTS→uint8、indices uint32→uint16），另修剪 fern.glb
  3 個冇用嘅 variant mesh。模型總量 6.50MB→4.60MB（連新貓籃），
  成頁載入約 8.81MB→約 6.9MB。量化腳本：
  goals/cat-raising-game-prototype/hidden_files/quantize_glb.py，
  量化前備份：hidden_files/pre-v7-models/。

## v8–v9（2026-12-13）：互動、載入畫面、效能、建築細節
- 貓用品互動：撳貓樹磨爪（後腳企起、前爪交替扒劍麻柱）再跳上棲木坐；
  撳餵食站食糧／飲水（頭部下沉+咀嚼／舔水動作）；撳藤籃跳入去瞓。
  自由活動時貓亦會自己去做呢啲嘢。
- 載入畫面：雙貓 SVG 圖案+真實載入進度百分比，載入失敗有重試掣。
- 效能：重複靜態小件（書、欄杆柱、蠟燭、餐具等）合併成 InstancedMesh，
  pixelRatio 上限 1.75；大廳 draw calls 由約 307 降至約 174。
- 建築重塑：樓梯深木踏板+酒紅地毯+金邊、議事長桌面板+車木桌腳、
  畫廊木地板+地毯、畫廊底板格仔天花+齒飾+鑲板圍邊（全部用現有
  Poly Haven CC0 貼圖，冇新資產）。磨爪柱移出貓窩邊，爪真係掂到柱。

## v10（2026-12-13）：模擬撳掣驗證 + 選單加區
- 用 CDP 模擬撳掣逐項驗證互動（地板金圈行路、藤籃瞓、貓樹磨爪跳棲木、
  餵食、留聲機、圖書館、設定、揀貓），搵到並修好兩個真 bug：
  前角貓樹／餵食站喺直向畫面撳唔到（選單加「貓樹」「餵食」兩區，
  共 9 掣，先去該區再撳道具）；跳落棲木後貓浮喺半空（到達時強制落地）。
  另外到達提示改揀最近嘅互動點（留聲機同圖書館範圍重疊時唔再揀錯）。

## v11（2026-12-13）：撳掣驗證完成 + 細屏選單 + 畫廊補光
- v10 未跑完嘅撳掣個案全部補跑通過（食糧→飲水、留聲機到達提示、
  圖書館到達），連同之前共 11/11 PASS。
- 375px 闊選單 9 掣全部放得入、標籤唔截斷（細屏專用 CSS 微調）。
- 妹妹磨爪企位修正，爪掂到劍麻柱（同哥哥一樣）。
- 畫廊底板加暖色補光，格仔天花同金邊睇得清。

## v12（2026-12-13）：減面效能 + 環境聲
- 三角形大減：克隆傢俬係大頭（餐椅 22k×10=220k，佔全場約 502k 嘅
  四成幾）。餐椅／搖椅／書櫃／半身像做 QEM 減面（22.0k→9.0k、
  11.9k→7.6k、10.1k→6.5k、17.5k→9.0k，UV／法線由最近原頂點轉移，
  保留量化格式），靜態克隆模型開啟 frustum culling。
  大廳 466×678：三角形約 502k→約 175k，draw calls 174→149；
  圖書館約 98k 三角形／68 calls。截圖對比 v10 大廳無可見質素倒退。
  成頁載入約 6.96MB→約 6.55MB。減面前備份：
  goals/cat-raising-game-prototype/hidden_files/pre-v12-models/，
  腳本 hidden_files/decimate_glb_v12.py（pyfqmr）。
- 環境聲：壁爐柴火噼啪（隨機爆裂聲）+ 火爐低鳴 + 房間底噪，全部
  WebAudio 程序噪聲生成，冇外部音檔，同留聲機共用 AudioContext；
  第一次撳畫面先開始（瀏覽器自動播放限制），跟「音樂及環境聲」
  設定開關，播留聲機時自動收細唔撞聲，切去背景自動暫停。

## v13（2026-12-13）：全尺寸 + 全區域最終驗證
- 大廳六個尺寸逐一截圖驗證（375×667／390×844／402×874／430×932／
  466×678 Duo 摺合／669×951 Duo 展開）：全部無橫向溢出、9 個選單掣
  標籤唔截斷、標題同揀貓掣唔重疊、雙貓清楚可分；draw calls 約
  135–150、三角形約 153k–175k。
- 十個區域 466×678 逐一驗證（壁爐／梳化／貓樹／圖書館／留聲機／
  餵食／藤籃／瞓覺／畫廊／畫廊底板）：減面傢俬同 frustum culling
  無缺件、無 UV 塗抹，標籤可讀。
- 修好一個缺陷：高身畫面「雙貓畫廊」標籤俾畫面頂截走一半，
  而家標籤頂太貼邊時自動隱藏。

## v14（2026-12-13）：梳化瞓覺鏡頭／畫像位置／哥哥色調
- 梳化區：瞓覺位由遠端扶手移到近鏡頭扶手，區域鏡頭角度同高度
  調整，成隻貓連垂尾睇得晒（之前只見到個頭凸出梳化背）。
- 左牆 Ronner-Knip《The Maine Coon》原本俾大理石柱+古董鐘完全遮住，
  移去壁爐旁火光位置並略為提亮，成幅畫睇得清；後牆右 Renoir
  原地驗證可讀，唔使改。
- 哥哥材質色調加深（偏冷灰藍、減少環境光沖淡），壁爐旁耳仔尾巴
  石板色讀得出，但背脊貼圖本身近奶白，仍偏淡（v15 處理）。
- 貓樹區截圖站位調整，妹妹唔再俾提示牌遮住（只係截圖站位，
  玩法不變）。

## v15（2026-12-13）：哥哥背脊貼圖調色
- 哥哥背脊原本貼圖近奶白，壁爐旁讀唔出藍重點。本地重染
  `models/brother.glb` 嘅 basecolor：用模型頂點位置+法線計
  「背脊／鞍部」權重（軀幹頂高、法線向上，頭尾同肚腩淡出），
  投影入 UV 空間做遮罩，只將鞍部染成石板灰藍（保留原有明暗
  紋理），肚腩／面保持奶油，深色重點同藍眼睛唔郁。
  壁爐同大廳截圖驗證：背脊讀到灰藍鞍，唔係成隻灰晒，
  同妹妹暖奶油海豹重點清楚可分。GLB 509,952→538,908B
  （basecolor JPEG 重編碼），成頁約 6.55MB→約 6.58MB。
  調色前備份：hidden_files/brother-pre-v15.glb，
  腳本 hidden_files/recolor-brother-v15.py。冇新資產，credits 不變。
