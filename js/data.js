/* ============ 航空公司 ============ */
const AIRLINES = {
  CA: { name: "中国国际航空", short: "国航", color: "#ff5d6c" },
  MU: { name: "中国东方航空", short: "东航", color: "#ff9f43" },
  CZ: { name: "中国南方航空", short: "南航", color: "#38bdf8" },
  HU: { name: "海南航空", short: "海航", color: "#ffd166" },
  "3U": { name: "四川航空", short: "川航", color: "#ff6fb5" },
  ZH: { name: "深圳航空", short: "深航", color: "#f472b6" },
  MF: { name: "厦门航空", short: "厦航", color: "#60a5fa" },
  CX: { name: "国泰航空", short: "国泰", color: "#3ddc97" },
  NH: { name: "全日空", short: "ANA", color: "#8b9dff" },
  JL: { name: "日本航空", short: "JAL", color: "#ff7a59" },
  KE: { name: "大韩航空", short: "大韩", color: "#5eead4" },
  OZ: { name: "韩亚航空", short: "韩亚", color: "#fda4af" },
  SQ: { name: "新加坡航空", short: "新航", color: "#fbbf24" },
  TG: { name: "泰国国际航空", short: "泰航", color: "#c084fc" },
  MH: { name: "马来西亚航空", short: "马航", color: "#7dd3fc" },
  EK: { name: "阿联酋航空", short: "阿联酋", color: "#f87171" },
  QR: { name: "卡塔尔航空", short: "卡塔尔", color: "#e879a9" },
  EY: { name: "阿提哈德航空", short: "阿提哈德", color: "#d4a373" },
  TK: { name: "土耳其航空", short: "土航", color: "#fb7185" },
  LH: { name: "汉莎航空", short: "汉莎", color: "#facc15" },
  AF: { name: "法国航空", short: "法航", color: "#93c5fd" },
  BA: { name: "英国航空", short: "英航", color: "#a5b4fc" },
  KL: { name: "荷兰皇家航空", short: "荷航", color: "#67e8f9" },
  UA: { name: "美国联合航空", short: "美联航", color: "#818cf8" },
  AA: { name: "美国航空", short: "美航", color: "#f97316" },
  DL: { name: "达美航空", short: "达美", color: "#f43f5e" },
  AC: { name: "加拿大航空", short: "加航", color: "#fb923c" },
  QF: { name: "澳洲航空", short: "澳航", color: "#ef4444" },
  NZ: { name: "新西兰航空", short: "新西兰", color: "#a3e635" }
};

const FALLBACK_COLORS = ["#38e1ff", "#ff5d6c", "#3ddc97", "#ffb454", "#ff6fb5", "#8b9dff", "#5eead4", "#fbbf24"];
const englishAirlines = Object.fromEntries(Object.entries(AIRLINES).map(([code, al]) =>
  [code, { ...al, name: EN[al.name] ?? al.name, short: EN[al.short] ?? al.short }]));
const localizedAirlines = () => isEnglish() ? englishAirlines : AIRLINES;
function airlineInfo(code, name) {
  const c = (code || "").toUpperCase();
  const ov = ((typeof state !== "undefined" && state.airlineColors) || {})[c];
  const ov2 = ((typeof state !== "undefined" && state.airlineColors2) || {})[c];
  const db = { ...localizedAirlines(), ...((typeof state !== "undefined" && state.customAirlines) || {}) };
  if (db[c]) return { code: c, ...db[c], ...(ov ? { color: ov } : {}), color2: ov2 || db[c].color2 || null };
  let h = 0;
  for (const ch of c + (name || "")) h = (h * 31 + ch.charCodeAt(0)) >>> 0;
  return { code: c || "??", name: name || c || tr("未知航司"), short: name || c || tr("其他"), color: ov || FALLBACK_COLORS[h % FALLBACK_COLORS.length], color2: ov2 || null };
}
/* 航司 logo：本地 vendor/airlines/{code}.png，缺失时回退为航司色二字码徽标 */
function alBadgeHTML(code) {
  const al = airlineInfo(code);
  return `<span class="al-badge" style="--c:var(--al-${al.code}, ${al.color})">${esc(code)}</span>`;
}
function airlineLogoHTML(code) {
  const safe = (code || "").toUpperCase().replace(/[^A-Z0-9]/g, "");
  if (!safe) return alBadgeHTML(code || "?");
  const al = airlineInfo(code);
  const src = al.logo || `vendor/airlines/${safe}.png`;
  return `<img class="al-logo" src="${esc(src)}" alt="${safe}">`;
}
if (typeof document !== "undefined") document.addEventListener("error", event => {
  const image = event.target;
  if (image.matches?.("img.al-logo")) image.outerHTML = alBadgeHTML(image.alt);
}, true);
/* iOS：logo 抓回后以 dataURL 存进 customAirlines（随 GitHub 同步跨设备）；空/非 PNG 拒收以回退徽标 */
async function fetchLogoNative(code) {
  const r = await NATIVE.fetch({ url: `https://images.kiwi.com/airlines/64x64/${code}.png`, method: "GET" });
  const clean = (r.bodyB64 || "").replace(/\s/g, "");
  if (r.status !== 200 || !clean) return { ok: false, error: "empty logo" };
  const bin = atob(clean);
  if (!bin.startsWith("\x89PNG\r\n\x1a\n")) return { ok: false, error: "not a png" };
  return { ok: true, logo: "data:image/png;base64," + clean };
}

/* ============ 存储：磁盘为主（serve.py / iOS 原生桥），浏览器仅作离线缓存 ============ */
const STORE_KEY = "flightlog.v1";
const SETTINGS_KEY = "flightlog.settings.v1";
const DATA_FILE = "data/flightlog.json";
/* iOS 壳在 documentStart 注入 window.flightlogNative（read/write/fetch）；PC 为 null */
const NATIVE = (typeof window !== "undefined" && window.flightlogNative) || null;

function loadState() {
  try {
    const raw = localStorage.getItem(STORE_KEY);
    if (raw) {
      const s = JSON.parse(raw);
      if (Array.isArray(s.flights)) return { flights: s.flights, customAirports: s.customAirports || {}, customAirlines: s.customAirlines || {}, airlineColors: s.airlineColors || {}, airlineColors2: s.airlineColors2 || {}, deleted: s.deleted || {}, fieldTs: s.fieldTs || {} };
    }
  } catch (e) { /* 缓存损坏时回退为空 */ }
  return { flights: [], customAirports: {}, customAirlines: {}, airlineColors: {}, airlineColors2: {}, deleted: {}, fieldTs: {} };
}
function loadSettings() {
  try { return JSON.parse(localStorage.getItem(SETTINGS_KEY)) || {}; } catch (e) { return {}; }
}

let diskReady = false;
let lastDiskSave = null;
let diskError = null;
const diskDirty = { data: false, settings: false };
const diskTimers = {};
const diskRevision = {data: 0, settings: 0};
let diskChain = Promise.resolve();
let diskFailToasted = false;
const PENDING_KEY = "flightlog.pending.v1";

function pendingFlags() {
  try { return JSON.parse(localStorage.getItem(PENDING_KEY)) || {}; } catch (e) { return {}; }
}
function setPending(channel, val) {
  const p = pendingFlags();
  if (val) p[channel] = true; else delete p[channel];
  mirrorWrite(PENDING_KEY, p);
}

const failedMirrors = new Set();
function mirrorWrite(key, obj) {
  try {
    localStorage.setItem(key, JSON.stringify(obj));
    failedMirrors.delete(key);
  } catch {
    // An old cached copy must never be flagged as a newer desktop edit.
    failedMirrors.add(key);
  }
}
function statePayload(state) {
  return { flights: state.flights, customAirports: state.customAirports, customAirlines: state.customAirlines || {}, airlineColors: state.airlineColors || {}, airlineColors2: state.airlineColors2 || {}, deleted: state.deleted || {}, fieldTs: state.fieldTs || {} };
}
/* 字典字段（自定义机场/航司、主题色）整表 LWW 同步所需的时间戳：内容变化才盖章 */
const FIELD_KEYS = ["customAirports", "customAirlines", "airlineColors", "airlineColors2"];
let fieldSnapshot = null;
function snapshotFields(state) {
  fieldSnapshot = {};
  for (const k of FIELD_KEYS) fieldSnapshot[k] = JSON.stringify(state[k] || {});
}
function stampFields(state) {
  const now = new Date().toISOString();
  state.fieldTs = state.fieldTs || {};
  for (const k of FIELD_KEYS) {
    const cur = JSON.stringify(state[k] || {});
    if (fieldSnapshot && fieldSnapshot[k] !== cur) state.fieldTs[k] = now;
    if (fieldSnapshot) fieldSnapshot[k] = cur;
  }
  if (!fieldSnapshot) snapshotFields(state);
}
function saveState(state) {
  stampFields(state);
  mirrorWrite(STORE_KEY, statePayload(state));
  queueDiskSave("data", () => statePayload(state));
  queueSync();
}
function saveSettings(s) {
  mirrorWrite(SETTINGS_KEY, s);
  queueDiskSave("settings", () => s);
  ghSettingsTouch();
  queueSync();
}

async function apiGet(channel) {
  if (NATIVE) {
    const r = await NATIVE.read(channel);
    return r && r.text ? JSON.parse(r.text) : null;
  }
  const resp = await fetch(`/api/${channel}`, { cache: "no-store" });
  if (resp.status === 404) return null;
  if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
  return resp.json();
}
async function diskPut(channel, payload) {
  if (NATIVE) {
    const r = await NATIVE.write(channel, JSON.stringify(payload));
    if (!r || !r.ok) throw new Error((r && r.error) || "native write failed");
    return { ok: true, savedAt: r.savedAt };
  }
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), 8000);
  try {
    const resp = await fetch(`/api/${channel}`, {
      method: "PUT",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
      signal: ctl.signal
    });
    if (!resp.ok) {
      let msg = `HTTP ${resp.status}`;
      try { msg = (await resp.json()).error || msg; } catch (e) { /* 忽略 */ }
      throw new Error(msg);
    }
    return resp.json();
  } finally { clearTimeout(timer); }
}
/* 仅本机配置（GitHub PAT/仓库/开关）：磁盘 local.json 优先，无服务时退浏览器缓存 */
const GH_LOCAL_KEY = "flightlog.gh.v1";
async function localGet() {
  try {
    const r = await apiGet("local");
    if (r && typeof r === "object") return r;
  } catch (e) { /* 无服务时退缓存 */ }
  try { return JSON.parse(localStorage.getItem(GH_LOCAL_KEY)) || {}; } catch (e) { return {}; }
}
async function localPut(obj) {
  mirrorWrite(GH_LOCAL_KEY, obj);
  try { await diskPut("local", obj); } catch (e) { /* 离线时缓存为准，恢复后补写 */ }
}

function queueDiskSave(channel, getPayload) {
  const revision = ++diskRevision[channel];
  diskDirty[channel] = true;
  // A desktop window can close before the debounce timer fires.
  const recoverable = !NATIVE?.recoverPendingWrites ||
    !failedMirrors.has(channel === "data" ? STORE_KEY : SETTINGS_KEY);
  if (NATIVE?.recoverPendingWrites) setPending(channel, recoverable);
  clearTimeout(diskTimers[channel]);
  diskTimers[channel] = setTimeout(() => {
    diskChain = diskChain.then(async () => {
      if (!diskDirty[channel] || revision !== diskRevision[channel]) return;
      try {
        const r = await diskPut(channel, getPayload());
        if (revision !== diskRevision[channel]) return;
        diskDirty[channel] = false;
        setPending(channel, false);
        diskReady = true;
        diskError = null;
        diskFailToasted = false;
        lastDiskSave = r.savedAt || new Date().toISOString();
        updateDiskStatus();
      } catch (e) {
        if (revision !== diskRevision[channel]) return;
        diskError = e.message || String(e);
        setPending(channel, recoverable);
        updateDiskStatus();
        if (!diskFailToasted) {
          diskFailToasted = true;
          toast(NATIVE?.recoverPendingWrites ? diskError : tr("磁盘保存失败（{0}）。修改已暂存浏览器，将自动重试；请确认 serve.py 正在运行。", diskError), "error");
        }
      }
    });
  }, 250);
}

/* 服务恢复后自动补写离线期间的修改 */
setInterval(() => {
  for (const ch of ["data", "settings"]) {
    if (diskDirty[ch]) queueDiskSave(ch, ch === "data" ? () => statePayload(state) : () => settings);
  }
}, 10000);

function updateDiskStatus() {
  const el = document.getElementById("disk-status");
  if (!el) return;
  el.classList.add("show");
  if (diskError) {
    el.className = "set-note show err";
    el.textContent = tr("⚠ 磁盘写入失败：{0}。修改已暂存浏览器，每 10 秒自动重试。", diskError);
  } else if (lastDiskSave) {
    el.className = "set-note show ok";
    el.textContent = NATIVE
      ? tr("✓ 已保存到本机 App 存储 · {0}", lastDiskSave.replace("T", " ").slice(0, 19))
      : tr("✓ 已保存到磁盘 {0} · {1}（旧版本自动备份于 data/backups/）", DATA_FILE, lastDiskSave.replace("T", " ").slice(0, 19));
  } else if (diskReady) {
    el.className = "set-note show ok";
    el.textContent = NATIVE ? tr("✓ 已连接本机 App 存储") : tr("✓ 已连接本地磁盘存储 {0}", DATA_FILE);
  } else {
    el.className = "set-note show err";
    el.textContent = NATIVE ? tr("⚠ 本机存储不可用，暂用浏览器缓存。") : tr("⚠ 未连接本地存储服务：请运行 python3 serve.py 后刷新，当前仅使用浏览器缓存。");
  }
}

/* 启动时以磁盘为准；磁盘尚无文件时把浏览器中的既有记录一次性迁移到磁盘 */
async function initDiskSync() {
  try {
    const [d, s] = await Promise.all([apiGet("data"), apiGet("settings")]);
    diskReady = true;
    const pend = pendingFlags();
    const mirror = loadState();
    if (d === null || pend.data || (!d.flights.length && mirror.flights.length)) {
      if (mirror.flights.length || pend.data) {
        await diskPut("data", mirror);
        setPending("data", false);
        lastDiskSave = new Date().toISOString();
        if (mirror.flights.length) toast(tr("已将浏览器中的 {0} 段记录迁移到磁盘 {1}", mirror.flights.length, DATA_FILE), "success");
      }
    } else {
      state.flights = Array.isArray(d.flights) ? d.flights : [];
      state.customAirports = d.customAirports || {};
      state.customAirlines = d.customAirlines || {};
      state.airlineColors = d.airlineColors || {};
      state.airlineColors2 = d.airlineColors2 || {};
      state.deleted = d.deleted || {};
      state.fieldTs = d.fieldTs || {};
      state.flights.forEach(enrich);
      mirrorWrite(STORE_KEY, statePayload(state));
      renderAll();
    }
    snapshotFields(state);
    const mirrorSettings = loadSettings();
    if ((s === null || pend.settings || !Object.keys(s).length) && (Object.keys(mirrorSettings).length || pend.settings)) {
      await diskPut("settings", mirrorSettings);
      setPending("settings", false);
    } else if (s && typeof s === "object") {
      Object.assign(settings, s);
      mirrorWrite(SETTINGS_KEY, settings);
      renderPanDirBtn();
    }
    updateDiskStatus();
  } catch (e) {
    diskReady = false;
    updateDiskStatus();
    toast(NATIVE ? tr("无法连接本机 App 存储，暂用浏览器缓存。") : tr("无法连接本地磁盘存储（serve.py），暂用浏览器缓存；服务恢复后自动写入磁盘。"), "error");
  }
}

/* ============ 地理与时间工具 ============ */
const EARTH_R = 6371;
const rad = d => d * Math.PI / 180;
const deg = r => r * 180 / Math.PI;

function haversineKm(a, b) {
  const dLat = rad(b.lat - a.lat), dLon = rad(b.lon - a.lon);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLon / 2) ** 2;
  return 2 * EARTH_R * Math.asin(Math.min(1, Math.sqrt(h)));
}

/* 大圆航线采样（球面插值），返回连续经度的 [lat, lon] 序列 */
function greatCirclePoints(a, b, n = 96) {
  const φ1 = rad(a.lat), λ1 = rad(a.lon), φ2 = rad(b.lat), λ2 = rad(b.lon);
  const d = 2 * Math.asin(Math.min(1, Math.sqrt(
    Math.sin((φ2 - φ1) / 2) ** 2 + Math.cos(φ1) * Math.cos(φ2) * Math.sin((λ2 - λ1) / 2) ** 2)));
  if (d < 1e-9) return [[a.lat, a.lon], [b.lat, b.lon]];
  const pts = [];
  let prevLon = null;
  for (let i = 0; i <= n; i++) {
    const f = i / n;
    const A = Math.sin((1 - f) * d) / Math.sin(d);
    const B = Math.sin(f * d) / Math.sin(d);
    const x = A * Math.cos(φ1) * Math.cos(λ1) + B * Math.cos(φ2) * Math.cos(λ2);
    const y = A * Math.cos(φ1) * Math.sin(λ1) + B * Math.cos(φ2) * Math.sin(λ2);
    const z = A * Math.sin(φ1) + B * Math.sin(φ2);
    let lon = deg(Math.atan2(y, x));
    const lat = deg(Math.atan2(z, Math.sqrt(x * x + y * y)));
    if (prevLon !== null) {
      while (lon - prevLon > 180) lon -= 360;
      while (lon - prevLon < -180) lon += 360;
    }
    prevLon = lon;
    pts.push([lat, lon]);
  }
  return pts;
}

/* 用 Intl 计算某时区在指定 UTC 时刻的偏移（分钟），自动处理夏令时 */
function tzOffsetMinutes(tz, utcMs) {
  const dtf = new Intl.DateTimeFormat("en-US", {
    timeZone: tz, hour12: false,
    year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", second: "2-digit"
  });
  const p = {};
  for (const part of dtf.formatToParts(new Date(utcMs))) p[part.type] = part.value;
  const asUTC = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour % 24, +p.minute, +p.second);
  return (asUTC - utcMs) / 60000;
}

function localToUTC(dateStr, timeStr, tz) {
  const guess = Date.parse(`${dateStr}T${timeStr}:00Z`);
  if (isNaN(guess)) return NaN;
  if (typeof tz === "number") return guess - tz * 3600000;
  let off = tzOffsetMinutes(tz, guess);
  let utc = guess - off * 60000;
  off = tzOffsetMinutes(tz, utc);
  return guess - off * 60000;
}

/* 计算飞行时长（分钟），到达时间早于起飞时自动按跨天处理 */
function durationBetweenMin(date, depTime, arrTime, da, aa) {
  if (!da || !aa || !date || !depTime || !arrTime) return 0;
  const depUTC = localToUTC(date, depTime, da.tz || "UTC");
  let arrUTC = localToUTC(date, arrTime, aa.tz || "UTC");
  if (isNaN(depUTC) || isNaN(arrUTC)) return 0;
  while (arrUTC <= depUTC) arrUTC += 86400000;
  let min = Math.round((arrUTC - depUTC) / 60000);
  if (min > 24 * 60) min = min % (24 * 60) || min;
  return min;
}
function flightDurationMin(f, airports) {
  return durationBetweenMin(f.date, f.depTime, f.arrTime, airports[f.dep], airports[f.arr]);
}

/* 实际起降时间 → 起降延误（分钟，正为晚）与实际飞行时长。
   实际时刻只记录钟点、日期未知，故以对应计划时刻为基准取最近的一天：
   跨日航班延误到次日时，计划到达已滚到次日，实际到达也须对齐到次日，
   否则会被算成"提前近一天"。锚定实际起飞会在延误跨越钟点边界时少滚一天。 */
function flightActuals(f, airports) {
  const out = { depDelayMin: null, arrDelayMin: null, actualDurationMin: null };
  const da = airports[f.dep], aa = airports[f.arr];
  if (!da || !aa || !f.date) return out;
  const DAY = 86400000;
  const depSch = f.depTime ? localToUTC(f.date, f.depTime, da.tz || "UTC") : NaN;
  let arrSch = f.arrTime ? localToUTC(f.date, f.arrTime, aa.tz || "UTC") : NaN;
  if (!isNaN(depSch) && !isNaN(arrSch)) while (arrSch <= depSch) arrSch += DAY;
  let depAct = f.depTimeAct ? localToUTC(f.date, f.depTimeAct, da.tz || "UTC") : NaN;
  let arrAct = f.arrTimeAct ? localToUTC(f.date, f.arrTimeAct, aa.tz || "UTC") : NaN;
  if (!isNaN(depAct) && !isNaN(depSch)) depAct += Math.round((depSch - depAct) / DAY) * DAY;
  if (!isNaN(arrAct) && !isNaN(arrSch)) arrAct += Math.round((arrSch - arrAct) / DAY) * DAY;
  if (!isNaN(depAct) && !isNaN(depSch)) out.depDelayMin = Math.round((depAct - depSch) / 60000);
  if (!isNaN(arrAct) && !isNaN(arrSch)) out.arrDelayMin = Math.round((arrAct - arrSch) / 60000);
  if (!isNaN(depAct) && !isNaN(arrAct)) {
    while (arrAct <= depAct) arrAct += DAY;
    out.actualDurationMin = Math.round((arrAct - depAct) / 60000);
  }
  return out;
}
function fmtDelay(min) {
  if (min == null) return "";
  const a = Math.abs(min), h = Math.floor(a / 60), m = a % 60;
  if (isEnglish()) return min ? fmtDuration(a) + (min > 0 ? " late" : " early") : "On time";
  const txt = h ? `${h}小时${m ? m + "分" : ""}` : `${m}分`;
  return min > 0 ? `晚${txt}` : min < 0 ? `早${txt}` : "准点";
}
function delayClass(min) {
  if (min == null) return "";
  return min > 15 ? "late" : min > 0 ? "warn" : "ok";
}

function flightDistanceKm(f, airports) {
  const da = airports[f.dep], aa = airports[f.arr];
  if (!da || !aa) return 0;
  return Math.round(haversineKm(da, aa));
}

/* ============ 格式化 ============ */
function fmtDuration(min) {
  if (!min) return "—";
  const h = Math.floor(min / 60), m = min % 60;
  if (isEnglish()) return [h && h + "h", m && m + "m"].filter(Boolean).join(" ");
  return m ? `${h}小时${m}分` : `${h}小时`;
}
function fmtDurationShort(min) {
  const h = Math.floor(min / 60), m = min % 60;
  return `${h}h${String(m).padStart(2, "0")}m`;
}
function fmtKm(km) { return km.toLocaleString(document.documentElement.lang); }
function fmtDateCN(dateStr) {
  const [y, m, d] = dateStr.split("-");
  if (isEnglish()) return new Date(dateStr + "T12:00:00").toLocaleDateString("en-US", {dateStyle:"medium"});
  return `${y}年${+m}月${+d}日`;
}
function weekdayCN(dateStr) {
  if (isEnglish()) return new Date(dateStr + "T12:00:00").toLocaleDateString("en-US", {weekday:"short"});
  return "周" + "日一二三四五六"[new Date(dateStr + "T12:00:00").getDay()];
}
function fmtUTCOffset(tz, dateStr) {
  try {
    const off = typeof tz === "number" ? tz : tzOffsetMinutes(tz, Date.parse(dateStr + "T12:00:00Z")) / 60;
    const sign = off >= 0 ? "+" : "−";
    const a = Math.abs(off);
    return `UTC${sign}${Math.floor(a)}${a % 1 ? ":30" : ""}`;
  } catch (e) { return ""; }
}

/* ============ 在线航班查询 ============
   默认：飞常准 MCP（后端 /api/lookup-vf 转发），覆盖全部日期含一年前历史，按次计费；
   回退：仅当飞常准额度耗尽时改用 AeroDataBox（RapidAPI，免费 600 units/月，仅近一年）。
   返回计划/实际时刻、机型、机号、航站楼；未填 Key 时提示配置或手动录入。 */
const ADB_HOST = "aerodatabox.p.rapidapi.com";
const LOOKUP_CACHE_KEY = "flightlog.lookupcache.v1";
const LOOKUP_USAGE_KEY = "flightlog.lookupusage.v1";
const LOOKUP_TTL = 10 * 60 * 1000;

function loadLookupCache() {
  try { return JSON.parse(localStorage.getItem(LOOKUP_CACHE_KEY)) || {}; } catch (e) { return {}; }
}
function saveLookupCache(c) {
  try { localStorage.setItem(LOOKUP_CACHE_KEY, JSON.stringify(c)); } catch (e) { /* 配额满时忽略 */ }
}
function lookupUsage() {
  const month = new Date().toISOString().slice(0, 7);
  try {
    const u = JSON.parse(localStorage.getItem(LOOKUP_USAGE_KEY));
    if (u && u.month === month) return u;
  } catch (e) { /* 忽略 */ }
  return { month, count: 0 };
}
function bumpLookupUsage(provider) {
  const u = lookupUsage();
  if (provider === "vf") u.vf = (u.vf || 0) + 1;
  else u.count++;
  try { localStorage.setItem(LOOKUP_USAGE_KEY, JSON.stringify(u)); } catch (e) { /* 忽略 */ }
  return u;
}
/* RapidAPI 通过响应头暴露真实剩余额度，优先于本地计数展示 */
function readQuota(resp) {
  if (!resp || !resp.headers || !resp.headers.get) return null;
  const limit = parseInt(resp.headers.get("x-ratelimit-limit"), 10);
  const remaining = parseInt(resp.headers.get("x-ratelimit-remaining"), 10);
  if (!isFinite(limit) || !isFinite(remaining)) return null;
  return { limit, remaining, ts: Date.now() };
}
function setQuota(q) {
  const u = lookupUsage();
  u.quota = q;
  try { localStorage.setItem(LOOKUP_USAGE_KEY, JSON.stringify(u)); } catch (e) { /* 忽略 */ }
}

async function adbFetch(path, key, timeoutMs = 12000) {
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), timeoutMs);
  try {
    return await fetch(`https://${ADB_HOST}${path}`, {
      headers: { "x-rapidapi-key": key, "x-rapidapi-host": ADB_HOST },
      signal: ctl.signal
    });
  } catch (err) {
    if (err && err.name === "AbortError") throw new Error(tr("查询超时（12 秒），请检查网络后重试"));
    throw new Error(tr("无法连接 AeroDataBox，请检查网络或代理设置"));
  } finally {
    clearTimeout(timer);
  }
}
function adbHttpError(resp) {
  if (resp.status === 401 || resp.status === 403) return new Error(tr("Key 无效或未订阅 AeroDataBox：请在 RapidAPI 订阅免费 Basic 档后重试"));
  if (resp.status === 429) return new Error(tr("本月免费额度已用完（600 units/月），下月自动恢复，或改用手动录入"));
  if (resp.status === 404 || resp.status === 204) return new Error(tr("该日期没有此航班记录，请核对航班号与日期，或改用手动录入"));
  if (!resp.ok) return new Error(tr("AeroDataBox 请求失败（HTTP {0}）", resp.status));
  return null;
}

// The local Python service returns the same lookup errors as the native client.
function lookupError(message) {
  const http = /^飞常准请求失败（HTTP (\d+)）$/.exec(message);
  if (http) return tr("飞常准查询失败（HTTP {0}）", http[1]);
  if (message.startsWith("无法连接飞常准：")) return tr("无法连接飞常准：{0}", message.split("：").slice(1).join("："));
  return tr(message);
}

const ADB_STATUS_CN = {
  Scheduled: "计划", Expected: "预计", CheckIn: "值机中", Boarding: "登机中", GateClosed: "舱门关闭",
  Departed: "已起飞", Active: "飞行中", EnRoute: "飞行中", Approaching: "进近中", Taxiing: "滑行中",
  Landed: "已落地", Arrived: "已到达", Cancelled: "已取消", Diverted: "备降", Delayed: "延误", Unknown: "状态未知"
};

function parseAdbFlight(fl, key) {
  const t = s => (s || "").slice(11, 16);
  const dep = fl.departure || {}, arr = fl.arrival || {};
  return {
    num: fl.number || key,
    airline: (fl.airline && fl.airline.iata) || key.slice(0, 2),
    airlineName: fl.airline ? fl.airline.name : "",
    dep: dep.airport ? (dep.airport.iata || "") : "",
    arr: arr.airport ? (arr.airport.iata || "") : "",
    depName: dep.airport ? dep.airport.name : "",
    arrName: arr.airport ? arr.airport.name : "",
    aircraft: (fl.aircraft && fl.aircraft.model) || "",
    reg: (fl.aircraft && fl.aircraft.reg) || "",
    depTime: t(dep.scheduledTime && dep.scheduledTime.local),
    arrTime: t(arr.scheduledTime && arr.scheduledTime.local),
    depTimeAct: t(dep.actualTime && dep.actualTime.local),
    arrTimeAct: t(arr.actualTime && arr.actualTime.local),
    depTerminal: dep.terminal || "",
    arrTerminal: arr.terminal || "",
    status: fl.status || "",
    statusCN: ADB_STATUS_CN[fl.status] || fl.status || "",
    source: "api",
    provider: "adb"
  };
}

/* 飞常准（VariFlight）MCP：AeroDataBox 不覆盖一年前的日期，历史航班由此补充。
   后端 /api/lookup-vf 以 streamable HTTP 调用网关工具 getFlightStatus。 */
const VF_AGE_DAYS = 365;
function lookupAgeDays(date) {
  return (Date.now() - Date.parse(date + "T00:00:00")) / 86400000;
}
function vfTime(s) {
  if (typeof s === "string") {
    const m = s.match(/(\d{1,2}):(\d{2})/);
    if (m) return `${m[1].padStart(2, "0")}:${m[2]}`;
  }
  return "";
}
function parseVfFlight(it, key) {
  return {
    num: it.FlightNo || key,
    airline: it.airlinesCode || (it.FlightNo || key).slice(0, 2),
    airlineName: it.FlightCompany || "",
    dep: it.FlightDepcode || "",
    arr: it.FlightArrcode || "",
    depName: it.FlightDepAirport || "",
    arrName: it.FlightArrAirport || "",
    aircraft: it.miniAirplaneModels || it.generic || "",
    reg: it.aircraftNumber || "",
    depTime: vfTime(it.FlightDeptimePlanDate),
    arrTime: vfTime(it.FlightArrtimePlanDate),
    depTimeAct: vfTime(it.FlightDeptimeDate),
    arrTimeAct: vfTime(it.FlightArrtimeDate),
    depTerminal: it.FlightDepTerminal || "",
    arrTerminal: it.FlightArrTerminal || "",
    status: it.FlightState || "",
    statusCN: it.FlightState || "",
    source: "api",
    provider: "vf"
  };
}
async function vfFetch(body, timeoutMs = 45000) {
  if (NATIVE) return vfFetchNative(body);
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), timeoutMs);
  try {
    const resp = await fetch("/api/lookup-vf", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
      signal: ctl.signal
    });
    const r = await resp.json().catch(() => null);
    if (r?.error) r.error = lookupError(r.error);
    if (!resp.ok || !r) throw new Error(r?.error || tr("飞常准查询失败（HTTP {0}）", resp.status));
    if (!r.ok) {
      const e = new Error(r.error || tr("飞常准查询失败"));
      e.quota = !!r.quota;
      throw e;
    }
    return r;
  } catch (err) {
    if (err && err.name === "AbortError") throw new Error(tr("飞常准查询超时（45 秒），请重试"));
    throw err;
  } finally {
    clearTimeout(timer);
  }
}

/* iOS 无 serve.py：经原生桥直连飞常准网关，握手/额度判定与 serve.py 同逻辑 */
const VF_MCP_URL = "https://c-gw.variflight.com/chat_message/mcp/api";
const VF_QUOTA_RE = /余额|额度|积分|欠费|不足|balance|credit|quota|insufficient|payment/i;
function b64ToText(b64) {
  const bin = atob(b64 || "");
  return new TextDecoder().decode(Uint8Array.from(bin, c => c.charCodeAt(0)));
}
async function vfRpcNative(payload, key, session) {
  const headers = {
    "Content-Type": "application/json",
    "Accept": "application/json, text/event-stream",
    "Authorization": "Bearer " + key
  };
  if (session) headers["Mcp-Session-Id"] = session;
  const r = await NATIVE.fetch({ url: VF_MCP_URL, method: "POST", headers, body: JSON.stringify(payload) });
  const text = b64ToText(r.bodyB64);
  const hd = r.headers || {};
  const sid = hd["mcp-session-id"] || hd["Mcp-Session-Id"] || null;
  if (r.status >= 400) { const e = new Error(text.slice(0, 300)); e.status = r.status; throw e; }
  if (/text\/event-stream/.test(hd["content-type"] || hd["Content-Type"] || "")) {
    let msg = null;
    for (const line of text.split("\n")) {
      if (!line.startsWith("data:")) continue;
      try { const cand = JSON.parse(line.slice(5).trim()); if (cand && (cand.result || cand.error)) msg = cand; } catch (e) { /* 非数据行 */ }
    }
    return { msg, sid };
  }
  return { msg: text.trim() ? JSON.parse(text) : null, sid };
}
async function vfSessionNative(payload, key) {
  const init = await vfRpcNative({ jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-03-26", capabilities: {}, clientInfo: { name: "flightlog", version: "1.0" } } }, key);
  try { await vfRpcNative({ jsonrpc: "2.0", method: "notifications/initialized" }, key, init.sid); } catch (e) { /* 通知失败不致命 */ }
  return (await vfRpcNative(payload, key, init.sid)).msg;
}
async function vfCallNative(payload, key) {
  let msg;
  try {
    msg = (await vfRpcNative(payload, key)).msg;
  } catch (e) {
    if ([400, 404, 406].includes(e.status) && /session/i.test(e.message || "")) msg = await vfSessionNative(payload, key);
    else throw e;
  }
  if (msg && msg.error && /session/i.test(JSON.stringify(msg.error))) msg = await vfSessionNative(payload, key);
  return msg;
}
async function vfFetchNative(body) {
  const key = (body.key || "").trim();
  if (!key) throw new Error(tr("请先在「设置」中填入飞常准 MCP Key"));
  const probe = !!body.probe;
  const payload = probe
    ? { jsonrpc: "2.0", id: 1, method: "tools/list" }
    : { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: body.airport ? "getAirportInfoByCode" : "getFlightStatus", arguments: body.airport ? { code: body.code } : { fnum: body.num, date: body.date } } };
  let msg;
  try {
    msg = await vfCallNative(payload, key);
  } catch (e) {
    if (e.status === 401) throw new Error(tr("飞常准 Key 无效：请在「设置」中核对 MCP Key（mcp.variflight.com 控制台创建）"));
    if (e.status === 402 || e.status === 403) { const q = new Error(tr("飞常准账户余额不足或 Key 已停用：请前往 mcp.variflight.com 控制台检查")); q.quota = true; throw q; }
    throw new Error(tr("无法连接飞常准：{0}", e.message || e));
  }
  if (!msg) throw new Error(tr("飞常准返回为空，请重试"));
  if (msg.error) {
    const emsg = String(msg.error.message || msg.error);
    const e = new Error(emsg); e.quota = VF_QUOTA_RE.test(emsg); throw e;
  }
  const res = msg.result || {};
  if (probe) return { ok: true, tools: (res.tools || []).map(t => t.name) };
  const text = ((res.content || []).find(c => c.type === "text") || {}).text || "";
  if (res.isError || text.startsWith("Error executing tool")) {
    const e = new Error(text || tr("飞常准工具执行失败")); e.quota = VF_QUOTA_RE.test(text); throw e;
  }
  let data = res.structuredContent;
  if (data == null) {
    if (!text) throw new Error(tr("飞常准返回为空，请重试"));
    try { data = JSON.parse(text); } catch (e) { throw new Error(tr("飞常准返回数据无法解析")); }
  }
  return { ok: true, payload: data };
}
async function testVfKey(key) {
  if (!key) throw new Error(tr("请先填入飞常准 MCP Key"));
  const r = await vfFetch({ probe: true, key }, 20000);
  return { tools: r.tools || [] };
}
function cacheLookupResult(cacheKey, result) {
  const cache = loadLookupCache();
  cache[cacheKey] = { ts: Date.now(), result };
  const keys = Object.keys(cache);
  if (keys.length > 60) delete cache[keys[0]];
  saveLookupCache(cache);
}

async function lookupFlight(num, date, apiKey, vfKey) {
  const key = (num || "").replace(/\s+/g, "").toUpperCase();
  if (!key || !date) throw new Error(tr("请输入航班号和日期"));
  const cacheKey = `${key}|${date}`;
  const cache = loadLookupCache();
  const hit = cache[cacheKey];
  if (hit && Date.now() - hit.ts < LOOKUP_TTL) return { ...hit.result, cached: true };
  const old = lookupAgeDays(date) > VF_AGE_DAYS;
  let fallback = false;
  if (vfKey) {
    try {
      const r = await vfFetch({ num: key, date, key: vfKey });
      bumpLookupUsage("vf");
      const payload = r.payload || {};
      const list = Array.isArray(payload.items) ? payload.items
        : (Array.isArray(payload.data) ? payload.data : (Array.isArray(payload) ? payload : []));
      const it = list[0];
      if (!it || !it.FlightDepcode || !it.FlightArrcode) throw new Error(tr("飞常准没有该航班在此日期的记录，请核对航班号与日期，或手动录入"));
      const result = parseVfFlight(it, key);
      cacheLookupResult(cacheKey, result);
      return result;
    } catch (err) {
      if (!err.quota) throw err;
      if (old) throw new Error(tr("飞常准额度已耗尽，且一年前航班无法回退 AeroDataBox：请前往 mcp.variflight.com 充值，或手动录入。"));
      if (!apiKey) throw new Error(tr("飞常准额度已耗尽：请在「设置」中配置 AeroDataBox Key 以自动回退，或充值后重试。"));
      fallback = true;
    }
  } else if (old) {
    throw new Error(tr("该日期已超过一年，AeroDataBox 不再覆盖：请在「设置」中填入飞常准 MCP Key 后查询，或手动录入。"));
  }
  if (apiKey) {
    const resp = await adbFetch(`/flights/number/${encodeURIComponent(key)}/${date}`, apiKey);
    bumpLookupUsage();
    const q = readQuota(resp);
    if (q) setQuota(q);
    const err = adbHttpError(resp);
    if (err) throw err;
    const data = await resp.json();
    const fl = Array.isArray(data) ? data[0] : data;
    if (!fl || !fl.departure || !fl.arrival) throw new Error(tr("API 返回数据不完整，请手动录入"));
    const result = parseAdbFlight(fl, key);
    if (fallback) result.fallback = true;
    cacheLookupResult(cacheKey, result);
    return result;
  }
  throw new Error(tr("未配置查询 API：请在「设置」中填入飞常准 MCP Key（默认）或 AeroDataBox 免费 Key 后查询，或直接手动录入。"));
}

/* 设置页「测试连接」：用最便宜的机场端点验证 Key 与订阅状态 */
async function testApiKey(key) {
  if (!key) throw new Error(tr("请先填入 RapidAPI Key"));
  const resp = await adbFetch("/airports/iata/PEK", key, 10000);
  bumpLookupUsage();
  const q = readQuota(resp);
  if (q) setQuota(q);
  const err = adbHttpError(resp);
  if (err) throw err;
  const ap = await resp.json();
  return { name: (ap && (ap.fullName || ap.name)) || tr("北京首都国际机场"), usage: lookupUsage() };
}