# Meowneys 許願牆後端 (Wishlist Backend)

Cloudflare Worker + KV，free tier。源碼：`worker.js`（單檔，module worker）。

- **Worker URL**：https://meowneys-wishlist.jacky19325.workers.dev
- **Worker 名**：`meowneys-wishlist`
- **KV namespace**：`meowneys-wishlist`（id `4a14fa42ff8d46d3aa6c2bd7d3d47c54`），binding 名 `WISHES_KV`
- **CORS**：所有回應 `Access-Control-Allow-Origin: *`，`OPTIONS` preflight 回 204（GitHub Pages 網頁版可直接 call）

## API Contract

### GET /api/wishes?sort=hot|new

`sort` 省略或唔係 `new` 一律當 `hot`。`hot` = likes 多→少（同 likes 新→舊）；`new` = 新→舊。最多回 200 個。

```json
{
  "wishes": [
    {
      "id": "mxkgi5qs-0f3081a2",
      "nickname": "開發者",
      "category": "feature",
      "title": "歡迎嚟到 Meowneys 許願牆 🐱",
      "body": "想要咩新功能？喺度許願啦！…",
      "likes": 0,
      "createdAt": "2026-12-12T11:34:31.828Z",
      "devReply": "（可選，只有開發者回覆過嘅願望先有呢個 field）"
    }
  ]
}
```

### POST /api/wishes

Request body（JSON）：

```json
{
  "nickname": "貓友暱稱",
  "category": "feature",
  "title": "想要桌面小工具",
  "body": "詳細講吓想要咩…",
  "deviceId": "裝置唯一 ID（app 自行產生並保存）",
  "honeypot": ""
}
```

| Field | 規則 |
|---|---|
| `nickname` | 可選，≤20 字；空白/省略 → `匿名貓友` |
| `category` | 必填。接受英文 code 或中文 label，儲存同回應一律用英文 code：`feature`（新功能/功能）、`bug`（報錯/問題回報/錯誤回報）、`improvement`（改進建議/改善建議/改進）、`other`（其他） |
| `title` | 必填，2–60 字 |
| `body` | 可選，≤500 字 |
| `deviceId` | 可選（建議俾）；只儲存 SHA-256 hash，唔會喺回應出現 |
| `honeypot` | 隱藏欄位，真人唔會填；有內容即拒絕（400 `invalid_submission`） |

成功：HTTP 201

```json
{ "ok": true, "wish": { "id": "…", "nickname": "…", "category": "feature", "title": "…", "body": "…", "likes": 0, "createdAt": "2026-12-12T13:34:35.772Z" } }
```

防濫用：

- 限流（per IP hash，IP 只存 hash）：每小時最多 3 個、每日最多 10 個（UTC 時段計），超限回 429 `rate_limited`
- nickname+title+body 連結（`http://`/`https://`/`www.`）多過 2 個 → 400 `spam_detected`
- 基本粗口/垃圾字眼過濾 → 400 `spam_detected`

### POST /api/wishes/:id/like

Request body：`{ "deviceId": "…" }`（必填，≤128 字）

成功：HTTP 200。同一裝置對同一願望只計一次 like，重複 like 回 `alreadyLiked: true`，likes 唔增加。

```json
{ "ok": true, "id": "mxkgi8sc-9a47a2dc", "likes": 2, "liked": true, "alreadyLiked": false }
```

### GET /

健康檢查：`{ "ok": true, "service": "meowneys-wishlist" }`

### 錯誤格式（所有錯誤一致）

```json
{ "ok": false, "error": { "code": "validation_error", "message": "標題要 2 至 60 個字" } }
```

| HTTP | code | 情況 |
|---|---|---|
| 400 | `invalid_json` | body 唔係有效 JSON |
| 400 | `validation_error` | 長度/分類/deviceId 唔合規格 |
| 400 | `invalid_submission` | honeypot 有內容 |
| 400 | `spam_detected` | 連結太多 / 含不當字眼 |
| 404 | `not_found` | 願望或路徑唔存在 |
| 429 | `rate_limited` | 提交太頻密 |

## 儲存設計（KV）

| Key | 內容 |
|---|---|
| `wishes:index` | 全部願望 JSON array（單一 index key，最多保留 500 個，超出刪最舊） |
| `meta:seeded` | 已 seed 歡迎願望標記 |
| `like:<wishId>:<deviceHash>` | like 去重標記 |
| `rl:h:<ipHash>:<YYYY-MM-DDTHH>` | 每小時提交計數（TTL 1 小時） |
| `rl:d:<ipHash>:<YYYY-MM-DD>` | 每日提交計數（TTL 24 小時） |

首次讀取時自動 seed 3 個開發者歡迎願望（`開發者`/`Meowneys 團隊`，其中一個有 `devReply` 示範）。

**一致性注意**：KV 係最終一致（eventual consistency），讀取用 `cacheTtl: 30`。實測新願望/like 之後，另一個 edge 節點最長約 30–60 秒先睇到最新 index；期間 like 一個啱啱建立嘅願望有機會回 404（重試即可），限流計數亦係近似值。許願牆規模細，呢個取捨可接受；將來要強一致可遷移去 D1。

## 管理（刪除願望 / 加 devReply）

冇 admin API。經 Cloudflare KV API 直接改 `wishes:index`：讀出 JSON array、刪走/修改願望（加 `devReply` field）、寫返。部署同清理測試數據都係用呢個方法。

## 重新部署

經 Muse Cloudflare connector（`/opt/hatch/bin/cloudflare execute`）：multipart PUT
`/accounts/{account_id}/workers/scripts/meowneys-wishlist`，metadata 含
`main_module: "worker.js"`、`compatibility_date: "2025-01-01"`、KV binding `WISHES_KV`；
再 POST `.../workers/scripts/meowneys-wishlist/subdomain` `{enabled:true}` 啟用 workers.dev。
