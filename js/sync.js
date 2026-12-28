/* ============ GitHub 跨设备同步 ============
   仓库仅存 flightlog.json 与 settings.json（剔除查询 Key）；
   GitHub PAT 与开关只存本机（data/local.json / App 沙盒），绝不进仓库。
   合并：航班按 id + updatedAt 取新、删除用 tombstone、字典字段整表 LWW、设置子集 LWW。 */
const GH_API = "https://api.github.com";
const GH_FILES = { data: "flightlog.json", settings: "settings.json" };
const SYNC_EXCLUDE_KEYS = ["apiKey", "vfKey"];
let gh = { enabled: false, token: "", repo: "", owner: "", settingsTs: "" };
let ghReady = false;
const ghStatus = { last: null, error: null, pending: false, busy: false, repoMissing: false };
let syncTimer = null;

function stableJson(v) {
  if (v === null || typeof v !== "object") return JSON.stringify(v);
  if (Array.isArray(v)) return "[" + v.map(stableJson).join(",") + "]";
  return "{" + Object.keys(v).sort().map(k => JSON.stringify(k) + ":" + stableJson(v[k])).join(",") + "}";
}
const jsonEq = (a, b) => stableJson(a) === stableJson(b);
function textToB64(text) {
  const bytes = new TextEncoder().encode(text);
  let bin = "";
  for (let i = 0; i < bytes.length; i += 8192) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 8192));
  return btoa(bin);
}

async function ghInit() {
  const cfg = await localGet();
  gh = { enabled: !!cfg.enabled, token: cfg.token || "", repo: cfg.repo || "", owner: cfg.owner || "", settingsTs: cfg.settingsTs || "" };
  ghReady = true;
  updateSyncUI();
  if (gh.enabled && gh.token && gh.repo) syncNow("boot");
}
async function ghSaveCfg() {
  await localPut({ enabled: gh.enabled, token: gh.token, repo: gh.repo, owner: gh.owner, settingsTs: gh.settingsTs });
}
function ghHeaders() {
  return { Authorization: `Bearer ${gh.token}`, Accept: "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28" };
}
async function ghReq(path, opts = {}, timeoutMs = 25000) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), timeoutMs);
  try {
    return await fetch(GH_API + path, { ...opts, headers: { ...ghHeaders(), ...(opts.headers || {}) }, signal: ctl.signal });
  } catch (e) {
    if (e && e.name === "AbortError") throw new Error(tr("GitHub 连接超时（25 秒），请检查网络"));
    throw new Error(tr("无法连接 GitHub（api.github.com），请检查网络"));
  } finally { clearTimeout(t); }
}
async function ghGetFile(name) {
  const r = await ghReq(`/repos/${gh.repo}/contents/${name}`);
  if (r.status === 404) return null;
  if (!r.ok) throw new Error(tr("GitHub 读取失败（HTTP {0}）", r.status));
  const j = await r.json();
  return { sha: j.sha, json: JSON.parse(b64ToText(j.content)) };
}
async function ghPutFile(name, obj, sha) {
  const body = { message: `FlightLog sync ${new Date().toISOString()}`, content: textToB64(JSON.stringify(obj, null, 2)) };
  if (sha) body.sha = sha;
  const r = await ghReq(`/repos/${gh.repo}/contents/${name}`, { method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
  if (r.status === 409 || r.status === 422) { const e = new Error("conflict"); e.conflict = true; throw e; }
  if (!r.ok) throw new Error(tr("GitHub 写入失败（HTTP {0}）", r.status));
  return (await r.json()).content.sha;
}

function mergeDeleted(a = {}, b = {}) {
  const out = { ...a };
  for (const [k, v] of Object.entries(b || {})) if (!out[k] || v > out[k]) out[k] = v;
  const cutoff = new Date(Date.now() - 180 * 86400000).toISOString();
  for (const k of Object.keys(out)) if (out[k] < cutoff) delete out[k];
  return out;
}
function mergeData(L, R) {
  if (!R) return L;
  const deleted = mergeDeleted(L.deleted, R.deleted);
  const byId = new Map();
  for (const f of R.flights || []) if (f && f.id) byId.set(f.id, f);
  for (const f of L.flights || []) if (f && f.id) {
    const r = byId.get(f.id);
    if (!r || (f.updatedAt || "") >= (r.updatedAt || "")) byId.set(f.id, f);
  }
  const flights = [...byId.values()].filter(f => !(deleted[f.id] && deleted[f.id] > (f.updatedAt || "")));
  flights.sort((x, y) => (x.date || "").localeCompare(y.date || "") || (x.num || "").localeCompare(y.num || ""));
  const out = { flights, deleted, fieldTs: {} };
  for (const k of FIELD_KEYS) {
    const lt = (L.fieldTs || {})[k] || "", rt = (R.fieldTs || {})[k] || "";
    const lv = L[k] || {}, rv = R[k] || {};
    /* 时间戳相同（含双方皆空的老数据/新设备）时按内容裁决：空表让位非空表，
       否则新设备拉不下远端字典、还会把空表推回仓库覆盖 */
    let takeR = rt > lt;
    if (rt === lt) takeR = !Object.keys(lv).length && Object.keys(rv).length > 0;
    out[k] = takeR ? rv : lv;
    out.fieldTs[k] = takeR ? rt : lt;
  }
  return out;
}
function settingsSyncVals() {
  const v = { ...settings };
  for (const k of SYNC_EXCLUDE_KEYS) delete v[k];
  return v;
}
function applyMerged(m) {
  state.flights = m.flights;
  state.customAirports = m.customAirports;
  state.customAirlines = m.customAirlines;
  state.airlineColors = m.airlineColors;
  state.airlineColors2 = m.airlineColors2;
  state.deleted = m.deleted;
  state.fieldTs = m.fieldTs;
  state.flights.forEach(enrich);
  snapshotFields(state);
  mirrorWrite(STORE_KEY, statePayload(state));
  queueDiskSave("data", () => statePayload(state));
}

async function syncNow(reason) {
  if (!ghReady || !gh.enabled || !gh.token || !gh.repo || ghStatus.busy) return;
  ghStatus.busy = true;
  updateSyncUI();
  try {
    for (let attempt = 0; attempt < 3; attempt++) {
      const repoResp = await ghReq(`/repos/${gh.repo}`);
      if (repoResp.status === 404) {
        ghStatus.repoMissing = true;
        throw new Error(tr("仓库不存在：请先点「创建私有仓库」"));
      }
      if (!repoResp.ok) throw new Error(tr("GitHub 仓库访问失败（HTTP {0}）", repoResp.status));
      ghStatus.repoMissing = false;
      const [rd, rs] = await Promise.all([ghGetFile(GH_FILES.data), ghGetFile(GH_FILES.settings)]);
      const local = statePayload(state);
      const merged = mergeData(local, rd && rd.json);
      let settingsChanged = false;
      if (rs && rs.json && (rs.json.updatedAt || "") > (gh.settingsTs || "")) {
        for (const [k, v] of Object.entries(rs.json.vals || {})) if (!SYNC_EXCLUDE_KEYS.includes(k)) settings[k] = v;
        gh.settingsTs = rs.json.updatedAt;
        settingsChanged = true;
      }
      const dataChanged = !jsonEq(merged, local);
      if (dataChanged) applyMerged(merged);
      if (settingsChanged) {
        mirrorWrite(SETTINGS_KEY, settings);
        queueDiskSave("settings", () => settings);
        renderPanDirBtn();
      }
      try {
        if (!rd || !jsonEq(merged, rd.json)) await ghPutFile(GH_FILES.data, merged, rd && rd.sha);
        const sv = { vals: settingsSyncVals(), updatedAt: gh.settingsTs || new Date().toISOString() };
        if (!rs || !jsonEq(sv, rs.json)) {
          await ghPutFile(GH_FILES.settings, sv, rs && rs.sha);
          gh.settingsTs = sv.updatedAt;
        }
      } catch (e) {
        if (e.conflict) continue;
        throw e;
      }
      await ghSaveCfg();
      ghStatus.last = new Date().toISOString();
      ghStatus.pending = false;
      ghStatus.error = null;
      if ((dataChanged || settingsChanged) && reason !== "boot") toast(tr("同步完成：已合并其它设备的更新"), "info");
      if (dataChanged || settingsChanged) renderAll();
      updateSyncUI();
      return;
    }
    throw new Error(tr("同步冲突重试次数用尽，请稍后重试"));
  } catch (e) {
    ghStatus.error = e.message || String(e);
    ghStatus.pending = true;
    updateSyncUI();
  } finally {
    ghStatus.busy = false;
    updateSyncUI();
  }
}
function queueSync() {
  if (!ghReady || !gh.enabled || !gh.token || !gh.repo) return;
  ghStatus.pending = true;
  clearTimeout(syncTimer);
  syncTimer = setTimeout(() => syncNow("auto"), 2500);
  updateSyncUI();
}
function ghSettingsTouch() {
  gh.settingsTs = new Date().toISOString();
}
setInterval(() => {
  if (ghStatus.pending && gh.enabled && gh.token && gh.repo && !ghStatus.busy) syncNow("retry");
}, 15000);

async function ghConnect(token) {
  gh.token = (token || "").trim();
  if (!gh.token) throw new Error(tr("请先粘贴 GitHub PAT"));
  const r = await ghReq("/user");
  if (r.status === 401 || r.status === 403) throw new Error(tr("PAT 无效或已过期：请在 GitHub → Settings → Developer settings → Personal access tokens 新建（repo 权限）"));
  if (!r.ok) throw new Error(tr("GitHub 连接失败（HTTP {0}）", r.status));
  const u = await r.json();
  gh.owner = u.login;
  if (!gh.repo) gh.repo = `${u.login}/flightlog-data`;
  const rr = await ghReq(`/repos/${gh.repo}`);
  ghStatus.repoMissing = rr.status === 404;
  await ghSaveCfg();
  updateSyncUI();
  return { login: u.login, repoMissing: ghStatus.repoMissing };
}
async function ghCreateRepo() {
  const name = gh.repo.split("/")[1] || "flightlog-data";
  const r = await ghReq("/user/repos", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ name, private: true, description: tr("FlightLog 跨设备同步数据（私有）") }) });
  if (r.status === 422) throw new Error(tr("同名仓库已存在：请改用其它仓库名"));
  if (!r.ok) throw new Error(tr("创建仓库失败（HTTP {0}）", r.status));
  ghStatus.repoMissing = false;
  await ghSaveCfg();
  await syncNow("create");
}

function updateSyncUI() {
  const note = document.getElementById("gh-status");
  const createBtn = document.getElementById("btn-gh-create");
  const syncBtn = document.getElementById("btn-gh-sync");
  if (createBtn) createBtn.hidden = !ghStatus.repoMissing;
  if (syncBtn) syncBtn.disabled = ghStatus.busy || !gh.enabled || !gh.token || !gh.repo;
  if (!note) return;
  if (!gh.enabled) { note.className = "set-note"; note.textContent = ""; return; }
  note.className = "set-note show";
  if (ghStatus.busy) { note.textContent = tr("正在同步…"); return; }
  if (ghStatus.error) { note.className = "set-note show err"; note.textContent = "✕ " + ghStatus.error + (ghStatus.pending ? tr("（每 15 秒自动重试）") : ""); return; }
  if (!gh.token || !gh.repo) { note.textContent = tr("粘贴 PAT 并点「连接」后启用同步。"); return; }
  note.className = "set-note show ok";
  note.textContent = ghStatus.last
    ? tr("✓ 已同步 {0} · {1}", ghStatus.last.replace("T", " ").slice(0, 19), gh.repo)
    : tr("✓ 已启用 · {0}（尚未同步）", gh.repo);
}