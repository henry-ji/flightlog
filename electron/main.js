const { app, BrowserWindow, ipcMain, shell, Menu } = require("electron");
const path = require("path");
const fs = require("fs");

const CHANNELS = { data: "flightlog.json", settings: "settings.json", local: "local.json" };
const ALLOWED_HOSTS = new Set(["api.github.com", "c-gw.variflight.com", "images.kiwi.com", "aerodatabox.p.rapidapi.com"]);
const MAX_BODY = 20 * 1024 * 1024;
const MAX_BACKUPS = 40;
let storeDir = null;

/* 与 serve.py / iOS 壳同契约：优先复用仓库数据目录（与浏览器版共享同一份磁盘数据），
   否则落在 App 私有目录；FLIGHTLOG_DATA_DIR 供验证与便携模式覆盖 */
function resolveStoreDir() {
  if (process.env.FLIGHTLOG_DATA_DIR) return path.resolve(process.env.FLIGHTLOG_DATA_DIR);
  const repo = path.join(app.getPath("documents"), "FlightLog", "data");
  if (fs.existsSync(repo)) return repo;
  return path.join(app.getPath("userData"), "data");
}

function atomicWrite(file, text) {
  const dir = path.dirname(file);
  fs.mkdirSync(dir, { recursive: true });
  if (fs.existsSync(file)) {
    const old = fs.readFileSync(file, "utf8");
    if (old !== text) {
      const bakDir = path.join(dir, "backups");
      fs.mkdirSync(bakDir, { recursive: true });
      const stamp = new Date().toISOString().replace(/[-:T]/g, "").slice(0, 14).replace(/(\d{8})(\d{6})/, "$1-$2");
      const name = path.basename(file, ".json");
      let bak = path.join(bakDir, `${name}-${stamp}.json`);
      for (let n = 1; fs.existsSync(bak); n++) bak = path.join(bakDir, `${name}-${stamp}-${n}.json`);
      fs.writeFileSync(bak, old);
      const backups = fs.readdirSync(bakDir).filter(f => f.startsWith(name + "-")).sort();
      for (const stale of backups.slice(0, Math.max(0, backups.length - MAX_BACKUPS))) fs.unlinkSync(path.join(bakDir, stale));
    }
  }
  const tmp = file + ".tmp";
  const fd = fs.openSync(tmp, "w");
  try {
    fs.writeSync(fd, text);
    fs.fsyncSync(fd);
  } finally {
    fs.closeSync(fd);
  }
  fs.renameSync(tmp, file);
  const dfd = fs.openSync(dir, "r");
  try { fs.fsyncSync(dfd); } finally { fs.closeSync(dfd); }
}

function channelPath(ch) {
  if (!Object.prototype.hasOwnProperty.call(CHANNELS, ch)) throw new Error("unknown channel");
  return path.join(storeDir, CHANNELS[ch]);
}

ipcMain.handle("fl:read", (e, ch) => {
  const p = channelPath(ch);
  if (!fs.existsSync(p)) return {};
  return { text: fs.readFileSync(p, "utf8") };
});

ipcMain.handle("fl:write", (e, ch, text) => {
  try {
    if (typeof text !== "string" || text.length === 0 || text.length > MAX_BODY) throw new Error("invalid body");
    JSON.parse(text);
    atomicWrite(channelPath(ch), text);
    return { ok: true, savedAt: new Date().toISOString() };
  } catch (err) {
    return { ok: false, error: String(err && err.message || err) };
  }
});

// A fixed packaged asset; the renderer cannot turn this into a file-read IPC.
let offlineLandMaskURI;
ipcMain.handle("fl:offline-land-mask", () => {
  if (offlineLandMaskURI === undefined) {
    const mask = fs.readFileSync(path.join(__dirname, "..", "ios", "FlightLog", "LandMask.png"));
    offlineLandMaskURI = "data:image/png;base64," + mask.toString("base64");
  }
  return offlineLandMaskURI;
});

ipcMain.handle("fl:fetch", async (e, req) => {
  const fail = msg => ({ status: 599, bodyB64: Buffer.from(String(msg)).toString("base64"), headers: {} });
  try {
    const u = new URL(String(req && req.url || ""));
    if (u.protocol !== "https:" || !ALLOWED_HOSTS.has(u.hostname)) return fail("host not allowed: " + u.hostname);
    const headers = {};
    for (const [k, v] of Object.entries((req && req.headers) || {})) if (typeof v === "string") headers[k] = v;
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), 35000);
    let r;
    try {
      r = await fetch(u.toString(), {
        method: String((req && req.method) || "GET").toUpperCase(),
        headers,
        body: typeof (req && req.body) === "string" ? req.body : undefined,
        redirect: "follow",
        signal: ctl.signal
      });
    } finally { clearTimeout(timer); }
    const buf = Buffer.from(await r.arrayBuffer());
    const hd = {};
    r.headers.forEach((v, k) => { hd[k.toLowerCase()] = v; });
    return { status: r.status, bodyB64: buf.toString("base64"), headers: hd };
  } catch (err) {
    return fail(err && err.message || err);
  }
});

function createWindow() {
  const win = new BrowserWindow({
    width: 1440, height: 900, minWidth: 1024, minHeight: 700,
    backgroundColor: "#080f1b", title: "FlightLog",
    webPreferences: {
      additionalArguments: ["--flightlog-language=" + (app.getPreferredSystemLanguages()[0] || app.getLocale())],
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true, sandbox: true, nodeIntegration: false
    }
  });
  win.loadFile(path.join(__dirname, "..", "index.html"));
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https:\/\//.test(url)) shell.openExternal(url);
    return { action: "deny" };
  });
  return win;
}

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.on("second-instance", () => {
    const w = BrowserWindow.getAllWindows()[0];
    if (w) { if (w.isMinimized()) w.restore(); w.focus(); }
  });
  app.whenReady().then(() => {
    // Windows 默认菜单（File/Edit/View…）对本应用无意义，整条移除；mac 保留系统菜单
    if (process.platform === "win32") Menu.setApplicationMenu(null);
    storeDir = resolveStoreDir();
    fs.mkdirSync(storeDir, { recursive: true });
    createWindow();
    app.on("activate", () => { if (BrowserWindow.getAllWindows().length === 0) createWindow(); });
  });
  app.on("window-all-closed", () => { if (process.platform !== "darwin") app.quit(); });
}