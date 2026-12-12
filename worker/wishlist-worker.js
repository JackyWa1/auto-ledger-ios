// Meowneys 許願牆 (wishlist) backend — Cloudflare Worker + KV (free tier)
// API contract: see README.md in this folder.
//
// Storage layout (KV namespace bound as WISHES_KV):
//   wishes:index          JSON array of wish objects (single index key)
//   meta:seeded           "1" once the welcome wishes have been seeded
//   like:<wishId>:<hash>  like dedup marker per device (no expiry)
//   rl:h:<ipHash>:<bucket>  hourly submit counter (TTL 1h)
//   rl:d:<ipHash>:<bucket>  daily submit counter (TTL 24h)
//
// Note: KV is eventually consistent and the index is read-modify-write, so
// under heavy concurrency a write could theoretically be lost / rate-limit
// counts are approximate. Fine for a wishlist at this scale.

const INDEX_KEY = "wishes:index";
const SEEDED_KEY = "meta:seeded";
const MAX_WISHES_STORED = 500;
const MAX_WISHES_RETURNED = 200;
const RATE_LIMIT_PER_HOUR = 3;
const RATE_LIMIT_PER_DAY = 10;

// Canonical category codes. Chinese labels are accepted on input and
// normalised to the code; responses always use the code.
const CATEGORY_ALIASES = {
  feature: "feature",
  "新功能": "feature",
  "功能": "feature",
  bug: "bug",
  "報錯": "bug",
  "問題回報": "bug",
  "錯誤回報": "bug",
  improvement: "improvement",
  "改進建議": "improvement",
  "改善建議": "improvement",
  "改進": "improvement",
  other: "other",
  "其他": "other",
};

// Small basic profanity / spam word list (substring match, case-insensitive).
const BLOCKED_WORDS = [
  "fuck", "shit", "bitch", "asshole", "porn", "casino", "viagra",
  "屌", "撚", "閪", "柒頭", "仆街", "冚家剷", "賭場", "色情", "援交",
];

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type",
  "Access-Control-Max-Age": "86400",
};

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", ...CORS_HEADERS },
  });
}

function errorJson(status, code, message) {
  return json({ ok: false, error: { code, message } }, status);
}

async function sha256Hex(text) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function newId() {
  return Date.now().toString(36) + "-" + crypto.randomUUID().slice(0, 8);
}

function publicWish(w) {
  const out = {
    id: w.id,
    nickname: w.nickname,
    category: w.category,
    title: w.title,
    body: w.body,
    likes: w.likes,
    createdAt: w.createdAt,
  };
  if (w.devReply) out.devReply = w.devReply;
  return out;
}

function seedWishes(now) {
  return [
    {
      id: newId(),
      nickname: "開發者",
      category: "feature",
      title: "歡迎嚟到 Meowneys 許願牆 🐱",
      body: "想要咩新功能？喺度許願啦！寫低你嘅諗法，其他貓友可以俾 like 支持，熱門願望我哋會優先考慮。",
      likes: 0,
      createdAt: new Date(now - 2 * 60 * 60 * 1000).toISOString(),
    },
    {
      id: newId(),
      nickname: "Meowneys 團隊",
      category: "improvement",
      title: "邊度唔好用？話俾我哋知",
      body: "邊個畫面唔順眼、邊個操作唔方便，都可以喺度講。我哋會定期睇許願牆，逐樣改進。",
      likes: 0,
      createdAt: new Date(now - 60 * 60 * 1000).toISOString(),
      devReply: "多謝大家支持 Meowneys！許願之前可以先碌吓有冇人許過同一個願，有嘅話俾個 like 就得，唔使重複許。",
    },
    {
      id: newId(),
      nickname: "開發者",
      category: "bug",
      title: "發現 bug？喺度報俾我哋",
      body: "記帳記錯、畫面出錯、撳唔到掣……喺度寫低發生咩事、點樣重現，我哋會盡快修好。",
      likes: 0,
      createdAt: new Date(now).toISOString(),
    },
  ];
}

async function loadWishes(env) {
  const raw = await env.WISHES_KV.get(INDEX_KEY, { cacheTtl: 30 });
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed)) return parsed;
    } catch (_) { /* fall through to seed */ }
  }
  const seeded = await env.WISHES_KV.get(SEEDED_KEY);
  if (!seeded) {
    const wishes = seedWishes(Date.now());
    await env.WISHES_KV.put(INDEX_KEY, JSON.stringify(wishes));
    await env.WISHES_KV.put(SEEDED_KEY, "1");
    return wishes;
  }
  return [];
}

async function saveWishes(env, wishes) {
  const trimmed = wishes.slice(-MAX_WISHES_STORED);
  await env.WISHES_KV.put(INDEX_KEY, JSON.stringify(trimmed));
  return trimmed;
}

function countLinks(text) {
  const matches = text.match(/https?:\/\/|www\./gi);
  return matches ? matches.length : 0;
}

function containsBlockedWord(text) {
  const lower = text.toLowerCase();
  return BLOCKED_WORDS.some((w) => lower.includes(w));
}

async function checkRateLimit(env, ipHash) {
  const now = new Date();
  const hourBucket = now.toISOString().slice(0, 13); // YYYY-MM-DDTHH (UTC)
  const dayBucket = now.toISOString().slice(0, 10); // YYYY-MM-DD (UTC)
  const hourKey = `rl:h:${ipHash}:${hourBucket}`;
  const dayKey = `rl:d:${ipHash}:${dayBucket}`;
  const [hourRaw, dayRaw] = await Promise.all([env.WISHES_KV.get(hourKey, { cacheTtl: 30 }), env.WISHES_KV.get(dayKey, { cacheTtl: 30 })]);
  const hourCount = parseInt(hourRaw || "0", 10) || 0;
  const dayCount = parseInt(dayRaw || "0", 10) || 0;
  if (hourCount >= RATE_LIMIT_PER_HOUR || dayCount >= RATE_LIMIT_PER_DAY) {
    return { limited: true, hourKey, dayKey, hourCount, dayCount };
  }
  return { limited: false, hourKey, dayKey, hourCount, dayCount };
}

async function bumpRateLimit(env, rl) {
  await Promise.all([
    env.WISHES_KV.put(rl.hourKey, String(rl.hourCount + 1), { expirationTtl: 3600 }),
    env.WISHES_KV.put(rl.dayKey, String(rl.dayCount + 1), { expirationTtl: 86400 }),
  ]);
}

async function handleList(request, env) {
  const url = new URL(request.url);
  const sort = url.searchParams.get("sort") === "new" ? "new" : "hot";
  const wishes = await loadWishes(env);
  const sorted = [...wishes].sort((a, b) => {
    if (sort === "hot" && b.likes !== a.likes) return b.likes - a.likes;
    return b.createdAt.localeCompare(a.createdAt);
  });
  return json({ wishes: sorted.slice(0, MAX_WISHES_RETURNED).map(publicWish) });
}

async function handleCreate(request, env) {
  let payload;
  try {
    payload = await request.json();
  } catch (_) {
    return errorJson(400, "invalid_json", "請求內容唔係有效 JSON");
  }
  if (!payload || typeof payload !== "object") {
    return errorJson(400, "invalid_json", "請求內容唔係有效 JSON");
  }

  // Honeypot: real users never fill this hidden field.
  if (typeof payload.honeypot === "string" && payload.honeypot.trim() !== "") {
    return errorJson(400, "invalid_submission", "提交失敗，請再試一次");
  }

  const nicknameRaw = typeof payload.nickname === "string" ? payload.nickname.trim() : "";
  const title = typeof payload.title === "string" ? payload.title.trim() : "";
  const body = typeof payload.body === "string" ? payload.body.trim() : "";
  const categoryInput = typeof payload.category === "string" ? payload.category.trim() : "";
  const category = CATEGORY_ALIASES[categoryInput] || CATEGORY_ALIASES[categoryInput.toLowerCase()];

  if ([...nicknameRaw].length > 20) {
    return errorJson(400, "validation_error", "暱稱最多 20 個字");
  }
  if ([...title].length < 2 || [...title].length > 60) {
    return errorJson(400, "validation_error", "標題要 2 至 60 個字");
  }
  if ([...body].length > 500) {
    return errorJson(400, "validation_error", "內容最多 500 個字");
  }
  if (!category) {
    return errorJson(400, "validation_error", "分類唔正確，可用：feature / bug / improvement / other（或新功能 / 報錯 / 改進建議 / 其他）");
  }

  const combined = `${nicknameRaw} ${title} ${body}`;
  if (countLinks(combined) > 2) {
    return errorJson(400, "spam_detected", "連結太多，唔可以提交");
  }
  if (containsBlockedWord(combined)) {
    return errorJson(400, "spam_detected", "內容包含唔適當字眼，唔可以提交");
  }

  const ip = request.headers.get("CF-Connecting-IP") || "unknown";
  const ipHash = (await sha256Hex("meowneys-wishlist:" + ip)).slice(0, 32);
  const rl = await checkRateLimit(env, ipHash);
  if (rl.limited) {
    return errorJson(429, "rate_limited", "提交太頻密，請遲啲再試（每小時最多 3 個、每日最多 10 個願望）");
  }

  const wish = {
    id: newId(),
    nickname: nicknameRaw || "匿名貓友",
    category,
    title,
    body,
    likes: 0,
    createdAt: new Date().toISOString(),
  };
  if (typeof payload.deviceId === "string" && payload.deviceId) {
    wish.deviceHash = (await sha256Hex("meowneys-device:" + payload.deviceId)).slice(0, 32);
  }

  const wishes = await loadWishes(env);
  wishes.push(wish);
  await saveWishes(env, wishes);
  await bumpRateLimit(env, rl);

  return json({ ok: true, wish: publicWish(wish) }, 201);
}

async function handleLike(request, env, wishId) {
  let payload = {};
  try {
    payload = await request.json();
  } catch (_) { /* handled below as missing deviceId */ }
  const deviceId = payload && typeof payload.deviceId === "string" ? payload.deviceId.trim() : "";
  if (!deviceId || deviceId.length > 128) {
    return errorJson(400, "validation_error", "需要 deviceId");
  }

  const wishes = await loadWishes(env);
  const wish = wishes.find((w) => w.id === wishId);
  if (!wish) {
    return errorJson(404, "not_found", "搵唔到呢個願望");
  }

  const deviceHash = (await sha256Hex("meowneys-device:" + deviceId)).slice(0, 32);
  const likeKey = `like:${wishId}:${deviceHash}`;
  const already = await env.WISHES_KV.get(likeKey, { cacheTtl: 30 });
  if (already) {
    return json({ ok: true, id: wishId, likes: wish.likes, liked: true, alreadyLiked: true });
  }

  wish.likes += 1;
  await env.WISHES_KV.put(likeKey, "1");
  await saveWishes(env, wishes);
  return json({ ok: true, id: wishId, likes: wish.likes, liked: true, alreadyLiked: false });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }
    if (request.method === "GET" && path === "/") {
      return json({ ok: true, service: "meowneys-wishlist" });
    }
    if (request.method === "GET" && path === "/api/wishes") {
      return handleList(request, env);
    }
    if (request.method === "POST" && path === "/api/wishes") {
      return handleCreate(request, env);
    }
    const likeMatch = path.match(/^\/api\/wishes\/([^/]+)\/like$/);
    if (request.method === "POST" && likeMatch) {
      return handleLike(request, env, decodeURIComponent(likeMatch[1]));
    }
    return errorJson(404, "not_found", "搵唔到呢個路徑");
  },
};
