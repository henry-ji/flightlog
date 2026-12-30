/* ============ 航迹 FlightLog · 主逻辑 ============ */
"use strict";

const state = loadState();
const settings = loadSettings();
let currentView = "map";
let editingId = null;
let drawerFlightId = null;
let drawerList = null;
const hiddenAirlines = new Set();
const logFilters = { q: "", airline: "", year: "", sort: "date-desc" };

const $ = id => document.getElementById(id);
const englishAirports = Object.fromEntries(Object.entries(AIRPORTS).map(([code, ap]) =>
  [code, { ...ap, name: EN[ap.name] ?? ap.name, city: EN[ap.city] ?? ap.city }]));
const getAirports = () => ({ ...(isEnglish() ? englishAirports : AIRPORTS), ...state.customAirports });
const countryName = ap => ap.custom ? ap.country : tr(ap.country);

function enrich(f) {
  const aps = getAirports();
  f.durationMin = flightDurationMin(f, aps);
  f.distanceKm = flightDistanceKm(f, aps);
  Object.assign(f, flightActuals(f, aps));
  return f;
}
state.flights.forEach(enrich);

/* ============ Toast ============ */
function toast(msg, type = "info", action) {
  const zone = $("toast-zone");
  const el = document.createElement("div");
  el.className = `toast lg lg--lite lg--thin ${type}`;
  el.innerHTML = `<span class="t-dot"></span><span>${esc(msg)}</span>`;
  if (action) {
    const btn = document.createElement("button");
    btn.textContent = action.label;
    btn.onclick = () => { action.fn(); dismiss(); };
    el.appendChild(btn);
  }
  zone.appendChild(el);
  const applyT = () => {
    el.style.opacity = Motion.value(el, "o");
    el.style.transform = `translateY(${Motion.value(el, "y")}px) scale(${Motion.value(el, "s")})`;
  };
  Motion.set(el, "o", 0); Motion.set(el, "y", 16); Motion.set(el, "s", .96);
  applyT();
  Motion.animate(el, "o", 1, { fade: true, response: .25, apply: applyT });
  Motion.animate(el, "y", 0, { damping: .83, response: .37, rest: .3, restV: 3, apply: applyT });
  Motion.animate(el, "s", 1, { damping: 1, response: .32, rest: .003, restV: .03, apply: applyT });
  let gone = false;
  const dismiss = () => {
    if (gone) return;
    gone = true;
    Motion.animate(el, "o", 0, { fade: true, response: .22, apply: applyT, onRest: () => el.remove() });
    Motion.animate(el, "y", 10, { damping: 1, response: .22, rest: .3, restV: 3, apply: applyT });
    Motion.animate(el, "s", .96, { damping: 1, response: .22, rest: .003, restV: .03, apply: applyT });
  };
  setTimeout(dismiss, action ? 6500 : 4200);
}

/* ============ 弹簧接线：抽屉 / 弹窗 / 分段指示块 ============ */
const drawerEl = $("drawer"), scrimEl = $("drawer-scrim"), mainEl = document.querySelector("main");
const drawerContent = $("drawer-content");
const logPage = $("view-log"), drawerTopbar = document.querySelector(".topbar");
let drawerW = 0;
const drawerWidth = () => drawerW || (drawerW = drawerEl.offsetWidth);
const drawerClosed = () => drawerWidth() + 60;
/* 单一 X 弹簧同时驱动抽屉位移、scrim 透明度与背景推远缩放，三者永远同帧 */
function writeDrawer(px) {
  drawerEl.style.transform = `translateX(${px}px)`;
  const p = Math.max(0, Math.min(1, 1 - px / drawerWidth()));
  scrimEl.style.opacity = currentView === "map" ? 0 : p;
  // Move the fade with the same spring as the panel, including interrupted drags.
  if (p > 0 && currentView !== "map") {
    logPage.style.setProperty("--covered", (drawerWidth() - px) + "px");
    logPage.style.setProperty("--log-alpha", 1 - .55 * p);
    drawerTopbar.style.setProperty("--bar-alpha", 1 - .5 * p);
  } else {
    logPage.style.removeProperty("--covered");
    logPage.style.removeProperty("--log-alpha");
    drawerTopbar.style.removeProperty("--bar-alpha");
  }
  mainEl.style.transform = p > 0 && currentView !== "map" ? `scale(${1 - .02 * p})` : "";
}
function springDrawerOpen() {
  drawerEl.inert = false;
  drawerEl.classList.add("show");
  scrimEl.classList.toggle("show", currentView !== "map");
  Motion.animate(drawerEl, "x", 0, { damping: 1, response: .38, rest: .5, restV: 5, apply: writeDrawer });
}
function closeDrawer(opts = {}) {
  drawerEl.inert = true;
  Motion.animate(drawerEl, "x", drawerClosed(), {
    damping: opts.damping ?? 1, response: .32, velocity: opts.velocity ?? 0,
    rest: .5, restV: 5, apply: writeDrawer,
    onRest: () => {
      drawerEl.classList.remove("show");
      scrimEl.classList.remove("show");
      drawerEl.style.transform = "";
      scrimEl.style.opacity = "";
      mainEl.style.transform = "";
      drawerContent.replaceChildren();
    }
  });
  drawerFlightId = null;
  drawerList = null;
}

const isSheet = () => matchMedia("(max-width: 720px)").matches;
function openModalMotion(wrap) {
  const modal = wrap.querySelector(".modal");
  wrap.classList.remove("closing");
  wrap.classList.add("show");
  wrap.scrollTop = 0;
  Motion.set(wrap, "o", 0, v => { wrap.style.opacity = v; });
  Motion.animate(wrap, "o", 1, { fade: true, response: .25, apply: v => { wrap.style.opacity = v; } });
  if (isSheet()) {
    const h = wrap.clientHeight;
    Motion.set(modal, "y", h, v => { modal.style.transform = `translateY(${v}px)`; });
    Motion.animate(modal, "y", 0, { damping: 1, response: .34, rest: .5, restV: 5, apply: v => { modal.style.transform = `translateY(${v}px)`; } });
  } else {
    /* materialize：缩放与透明度同帧到达，玻璃材质像"实体浮现"而非单纯淡入 */
    Motion.set(modal, "s", .96, v => { modal.style.transform = `scale(${v})`; });
    Motion.set(modal, "o", 0, v => { modal.style.opacity = v; });
    Motion.animate(modal, "s", 1, { damping: 1, response: .32, rest: .003, restV: .03, apply: v => { modal.style.transform = `scale(${v})`; } });
    Motion.animate(modal, "o", 1, { fade: true, response: .25, apply: v => { modal.style.opacity = v; } });
  }
}
function closeModal(id, opts = {}) {
  const wrap = $(id);
  if (!wrap.classList.contains("show") || wrap.classList.contains("closing")) return;
  wrap.classList.add("closing");
  const modal = wrap.querySelector(".modal");
  const finish = () => {
    wrap.classList.remove("show", "closing");
    wrap.style.opacity = "";
    modal.style.transform = "";
    modal.style.opacity = "";
  };
  Motion.animate(wrap, "o", 0, { fade: true, response: .22, apply: v => { wrap.style.opacity = v; } });
  if (isSheet()) {
    Motion.animate(modal, "y", wrap.clientHeight + 40, {
      damping: opts.damping ?? 1, response: .3, velocity: opts.velocity ?? 0,
      rest: .5, restV: 5, apply: v => { modal.style.transform = `translateY(${v}px)`; }, onRest: finish
    });
  } else {
    Motion.animate(modal, "s", .96, { damping: 1, response: .22, rest: .003, restV: .03, apply: v => { modal.style.transform = `scale(${v})`; } });
    Motion.animate(modal, "o", 0, { fade: true, response: .2, apply: v => { modal.style.opacity = v; }, onRest: finish });
  }
}

/* 分段控件滑动指示块：X/Y/宽/高 四路独立弹簧 */
function segMove(container, ind, btn, instant = false) {
  const target = { sx: btn.offsetLeft, sy: btn.offsetTop, sw: btn.offsetWidth, sh: btn.offsetHeight };
  const apply = () => {
    ind.style.transform = `translate(${Motion.value(container, "sx")}px, ${Motion.value(container, "sy")}px)`;
    ind.style.width = Motion.value(container, "sw") + "px";
    ind.style.height = Motion.value(container, "sh") + "px";
  };
  for (const k of ["sx", "sy", "sw", "sh"]) {
    if (instant) Motion.set(container, k, target[k]);
    else Motion.animate(container, k, target[k], { damping: .83, response: .37, rest: .3, restV: 3, apply });
  }
  apply();
}
const navEl = $("main-nav"), baseEl = document.querySelector(".basemap-switch");
const navInd = document.createElement("span"); navInd.className = "seg-ind"; navEl.prepend(navInd);
const baseInd = document.createElement("span"); baseInd.className = "seg-ind"; baseEl.prepend(baseInd);
// 浏览器页面级缩放手势全局禁用；地图捏合由 Leaflet touchZoom 与 onMapWheel 自行接管
document.addEventListener("wheel", e => { if (e.ctrlKey) e.preventDefault(); }, { passive: false });
document.addEventListener("gesturestart", e => e.preventDefault(), { passive: false });
document.addEventListener("gesturechange", e => e.preventDefault(), { passive: false });
document.addEventListener("touchmove", e => {
  if (e.touches.length > 1 && !e.target.closest?.(".leaflet-container, .offline-globe")) e.preventDefault();
}, { passive: false });
function moveNavInd(instant = false) {
  const b = navEl.querySelector(".nav-btn.active");
  if (b) segMove(navEl, navInd, b, instant);
}
function moveBaseInd(instant = false) {
  const b = baseEl.querySelector("button.active");
  if (b) segMove(baseEl, baseInd, b, instant);
}

// 外观只保存在当前设备，地图按底图决定控件配色。
const DEFAULT_BASEMAP = "globe", BASEMAP_KEY = "flightlog.basemap.v1";
let currentBasemap = null, offlineGlobe = null, offlineCamera = null;
const appearanceKey = "flightlog.appearance";
const systemDark = matchMedia("(prefers-color-scheme: dark)");
const appearance = $("appearance");
function applyAppearance() {
  const mode = appearance.querySelector(":checked").value;
  const dark = mode === "dark" || (mode === "auto" && systemDark.matches);
  // 地图共用一套玻璃基底，街道地图和浅色地球使用相同的深色前景。
  const root = document.documentElement;
  root.dataset.theme = currentView === "map" || dark ? "dark" : "light";
  root.toggleAttribute("data-light-map", currentBasemap === "streets" || (currentBasemap === DEFAULT_BASEMAP && !dark));
  if (offlineGlobe && offlineGlobe.surface.daylight !== !dark) {
    offlineGlobe.surface.setLightMode(!dark);
    offlineGlobe.refresh();
  }
}
function restoreAppearance(value) {
  const inputs = appearance.querySelectorAll("input");
  const choice = Array.from(inputs).find(input => input.value === value);
  (choice || inputs[0]).checked = true;
  applyAppearance();
}
try { restoreAppearance(localStorage.getItem(appearanceKey)); } catch { restoreAppearance(null); }
appearance.addEventListener("change", event => {
  applyAppearance();
  try { localStorage.setItem(appearanceKey, event.target.value); }
  catch { toast(tr("外观已切换，但未能保存到本机"), "info"); }
});
systemDark.addEventListener("change", applyAppearance);
window.addEventListener("storage", event => {
  if (event.key === appearanceKey) restoreAppearance(event.newValue);
});

/* ============ 视图切换 ============ */
function switchView(view) {
  if (currentView !== view && (drawerList || drawerFlightId)) closeDrawer();
  currentView = view;
  applyAppearance();
  document.querySelectorAll(".nav-btn").forEach(b => b.classList.toggle("active", b.dataset.view === view));
  document.querySelectorAll(".view").forEach(v => v.classList.toggle("active", v.id === `view-${view}`));
  if (view === "map") {
    ensureMap();
    setTimeout(resizeCurrentMap, 60);
  }
  if (view === "log") renderLog();
  if (view === "stats") renderStatsView();
  window.scrollTo({ top: 0 });
  const el = $(`view-${view}`);
  Motion.set(el, "o", 0, v => { el.style.opacity = v; });
  Motion.set(el, "vy", 8, v => { el.style.transform = `translateY(${v}px)`; });
  Motion.animate(el, "o", 1, { fade: true, response: .28, apply: v => { el.style.opacity = v; } });
  Motion.animate(el, "vy", 0, { damping: 1, response: .3, rest: .1, restV: 1, apply: v => { el.style.transform = v ? `translateY(${v}px)` : ""; } });
  moveNavInd();
}
document.querySelectorAll(".nav-btn").forEach(b => b.addEventListener("click", () => switchView(b.dataset.view)));

/* ============ 地图 ============ */
let map = null, routeLayer = null, airportLayer = null, baseLayer = null, labelLayer = null;
let tileWarned = false;

const BASEMAPS = {
  dark: {
    url: "https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Dark_Gray_Base/MapServer/tile/{z}/{y}/{x}",
    opts: { maxNativeZoom: 16, maxZoom: 19, attribution: "Esri, HERE, Garmin, &copy; OpenStreetMap" },
    labels: "https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Dark_Gray_Reference/MapServer/tile/{z}/{y}/{x}"
  },
  satellite: {
    url: "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}",
    opts: { maxNativeZoom: 19, maxZoom: 19, attribution: "Esri, Maxar, Earthstar Geographics" },
    labels: "https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}"
  },
  streets: {
    url: "https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}",
    opts: { maxNativeZoom: 19, maxZoom: 19, attribution: "Esri, HERE, Garmin, &copy; OpenStreetMap" }
  }
};

let pinchSnapTimer = 0, lastWheelTs = 0;
function onMapWheel(e) {
  if (!map || currentBasemap === DEFAULT_BASEMAP) return;
  e.preventDefault();
  const now = performance.now();
  const gap = now - lastWheelTs;
  lastWheelTs = now;
  const point = map.mouseEventToContainerPoint(e);
  if (e.ctrlKey) {
    // 触控板捏合：浏览器以 ctrl+wheel 上报，临时取消 zoomSnap 获得连续缩放
    map.options.zoomSnap = 0;
    clearTimeout(pinchSnapTimer);
    pinchSnapTimer = setTimeout(() => { map.options.zoomSnap = .5; }, 160);
    const z = Math.min(map.getMaxZoom(), Math.max(map.getMinZoom(), map.getZoom() - e.deltaY * .02));
    map.setZoomAround(point, z, { animate: false });
    return;
  }
  const trackpad = e.deltaMode === 0 &&
    (e.deltaX !== 0 || !Number.isInteger(e.deltaY) || Math.abs(e.deltaY) < 40 || gap < 60);
  if (trackpad) {
    const k = settings.panDir === "scroll" ? -1 : 1;
    map.panBy([k * e.deltaX, k * e.deltaY], { animate: false });
    const c = map.getCenter();
    if (c.lng > 180 || c.lng < -180) {
      map.setView([c.lat, ((c.lng + 180) % 360 + 360) % 360 - 180], map.getZoom(), { animate: false });
    }
  } else {
    map.setZoomAround(point, map.getZoom() + (e.deltaY > 0 ? -1 : 1), { animate: false });
  }
}

function buildOnlineMap() {
  if (map) return;
  map = L.map("map", {
    center: [32, 105], zoom: 3, minZoom: 1.5, maxZoom: 18, zoomSnap: .5,
    zoomControl: false, scrollWheelZoom: false, worldCopyJump: true, attributionControl: true,
    maxBounds: [[-85, -540], [85, 540]], maxBoundsViscosity: .6
  });
  map.getContainer().addEventListener("wheel", onMapWheel, { passive: false });
  map.on("click", e => {
    if (e.sourceTarget === map) clearMapSelection();
  });
  map.on("zoomend", renderMapRoutes);
  map.on("resize", renderMapRoutes);
  map.attributionControl.setPrefix(false);
  L.control.zoom({ position: "topright" }).addTo(map);
  renderZoomLabels();
  routeLayer = L.layerGroup().addTo(map);
  airportLayer = L.layerGroup().addTo(map);
  document.dispatchEvent(new CustomEvent("flightlog:leaflet-ready", { detail: map }));
}

function resizeCurrentMap() {
  if (currentBasemap === DEFAULT_BASEMAP) offlineGlobe?.resize();
  else map?.invalidateSize();
}

function ensureMap() {
  if (currentBasemap) return;
  let initial = DEFAULT_BASEMAP;
  try {
    const saved = localStorage.getItem(BASEMAP_KEY);
    if (Object.hasOwn(BASEMAPS, saved)) initial = saved;
  } catch (e) { /* 没有可读的本机设置，保持离线默认 */ }
  syncAirlineVars();
  setBasemap(initial);
  renderHUD();
  renderLegend();
}
function clearOnlineTiles() {
  if (baseLayer) { map.removeLayer(baseLayer); baseLayer = null; }
  if (labelLayer) { map.removeLayer(labelLayer); labelLayer = null; }
}
function installOnlineTiles(key) {
  const b = BASEMAPS[key];
  /* fadeAnimation:false —— 水平 pan 跨越 ±180° 时中心会跳回 360°，
     若开启瓦片淡入，整幅底图会被当作新瓦片重新淡入而闪烁；关闭后相同瓦片瞬时替换，画面连续。 */
  baseLayer = L.tileLayer(b.url, { ...b.opts, fadeAnimation: false });
  baseLayer.on("tileerror", () => {
    if (currentBasemap === key && !tileWarned) {
      tileWarned = true;
      toast(tr("部分底图瓦片加载失败（网络原因），可切换其他底图"), "info");
    }
  });
  baseLayer.addTo(map);
  if (b.labels) {
    labelLayer = L.tileLayer(b.labels, { maxNativeZoom: 16, maxZoom: 19, opacity: .9, fadeAnimation: false }).addTo(map);
  }
}

// Match the local angular scale of the orthographic globe and Mercator map.
function globeCameraToMap(camera, width, height) {
  const latitude = Math.max(-85.05112878, Math.min(85.05112878, camera.latitude));
  const longitude = ((camera.longitude + 180) % 360 + 360) % 360 - 180;
  const radius = Math.min(width, height) * .445 * camera.zoom;
  const zoom = Math.log2(radius * 2 * Math.PI * Math.cos(latitude * Math.PI / 180) / 256);
  return { latitude, longitude, zoom };
}
function mapCameraToGlobe(center, zoom, width, height) {
  const latitude = center.lat;
  const longitude = ((center.lng + 180) % 360 + 360) % 360 - 180;
  const radius = 256 * Math.pow(2, zoom) / (2 * Math.PI * Math.cos(latitude * Math.PI / 180));
  const globeZoom = Math.max(.72, Math.min(110, radius / (Math.min(width, height) * .445)));
  return { latitude, longitude, zoom: globeZoom };
}

function setBasemap(key, save = false) {
  if (key !== DEFAULT_BASEMAP && !Object.hasOwn(BASEMAPS, key)) return;
  if (save) {
    try { localStorage.setItem(BASEMAP_KEY, key); } catch (e) { /* 仍允许当前会话切换 */ }
  }
  if (key === currentBasemap) return;
  let transferredView = null;
  if (currentBasemap === DEFAULT_BASEMAP && key !== DEFAULT_BASEMAP && offlineGlobe) {
    const {width,height} = offlineGlobe;
    if (width > 0 && height > 0) transferredView = globeCameraToMap(offlineGlobe.getCamera(), width, height);
  } else if (currentBasemap && currentBasemap !== DEFAULT_BASEMAP && key === DEFAULT_BASEMAP && map) {
    const size = map.getSize();
    if (size.x > 0 && size.y > 0) offlineCamera = mapCameraToGlobe(map.getCenter(), map.getZoom(), size.x, size.y);
  }
  currentBasemap = key;
  document.documentElement.dataset.basemap = key;
  applyAppearance();
  baseEl.querySelectorAll("button").forEach(btn => {
    const on = btn.dataset.base === key;
    btn.classList.toggle("active", on);
    btn.setAttribute("aria-pressed", String(on));
  });
  moveBaseInd();
  const offline = key === DEFAULT_BASEMAP;
  if (offline) clearOnlineTiles();
  $("map").hidden = offline;
  $("offline-map").hidden = !offline;
  $("offline-globe-tools").hidden = !offline;
  renderGestureHint();
  $("btn-pan-dir").hidden = offline;
  if (offline) {
    const native = window.flightlogNative;
    const textureURL = typeof native?.getOfflineLandMask === "function"
      ? native.getOfflineLandMask() : "ios/FlightLog/LandMask.png";
    try {
      offlineGlobe = new OfflineGlobeMap($("offline-map"), {
        textureURL, camera: offlineCamera, panDirection: () => settings.panDir,
        tooltip: globeTooltip, select: selectGlobeFeature,
        onEmptyClick: clearMapSelection
      });
    } catch (error) {
      const status = document.createElement("div");
      status.className = "offline-globe-status";
      status.setAttribute("role", "status");
      status.textContent = tr("此设备无法打开本地地球，可手动切换到其他底图。");
      $("offline-map").replaceChildren(status);
    }
    renderMapRoutes();
    return;
  }
  if (offlineGlobe) {
    offlineCamera = offlineGlobe.getCamera();
    offlineGlobe.destroy();
    offlineGlobe = null;
  }
  const firstOnline = !map;
  buildOnlineMap();
  clearOnlineTiles();
  map.invalidateSize({ pan: false });
  if (transferredView) {
    const previousSnap = map.options.zoomSnap;
    try {
      map.options.zoomSnap = 0;
      map.setView([transferredView.latitude, transferredView.longitude],
        Math.min(map.getMaxZoom(), Math.max(map.getMinZoom(), transferredView.zoom)), {animate:false});
    } finally { map.options.zoomSnap = previousSnap; }
  } else if (firstOnline) fitAllRoutes(false);
  installOnlineTiles(key);
  renderMapRoutes();
}
baseEl.querySelectorAll("button").forEach(btn =>
  btn.addEventListener("click", () => setBasemap(btn.dataset.base, true)));
$("offline-zoom-in").addEventListener("click", () => { offlineGlobe?.zoom(1.32); offlineGlobe?.refresh(); });
$("offline-zoom-out").addEventListener("click", () => { offlineGlobe?.zoom(1 / 1.32); offlineGlobe?.refresh(); });

/* 墨卡托投影下跨赤道大圆几乎呈直线，故在大圆基础上叠加屏幕比例弧高；
   弧高设上限，放大后收敛贴合真实航径。zoomend 时重算。
   投影/反投影用不取整的 project/unproject，且采样间距随缩放自适应（~6px），
   避免低缩放下像素网格量化噪声形成锯齿。 */
function routeArcPoints(a, b) {
  const z = map.getZoom();
  const e0 = map.project(a, z), e1 = map.project(b, z);
  const chord = Math.hypot(e1.x - e0.x, e1.y - e0.y);
  const n = Math.max(24, Math.min(100, Math.round(chord / 6)));
  const gc = greatCirclePoints(a, b, n);
  const P = gc.map(p => map.project(p, z));
  const dx = P[n].x - P[0].x, dy = P[n].y - P[0].y;
  const len = Math.hypot(dx, dy);
  if (len < 1) return gc;
  let nx = dy / len, ny = -dx / len;
  if (ny > 0) { nx = -nx; ny = -ny; }
  const bow = Math.min(Math.max(len * .12, 5), 70);
  return P.map((p, i) => {
    const w = Math.sin(Math.PI * i / n) * bow;
    return map.unproject(L.point(p.x + nx * w, p.y + ny * w), z);
  });
}

/* 屏幕空间垂直偏移 px 像素，用于双主题色航司的平行双线 */
function offsetArc(pts, px) {
  const z = map.getZoom();
  const P = pts.map(p => map.project(p, z));
  return P.map((p, i) => {
    const a = P[Math.max(0, i - 1)], b = P[Math.min(P.length - 1, i + 1)];
    const dx = b.x - a.x, dy = b.y - a.y;
    const len = Math.hypot(dx, dy) || 1;
    return map.unproject(L.point(p.x + (dy / len) * px, p.y - (dx / len) * px), z);
  });
}

/* 合并航线悬停提示：平铺该起终点全部航班 */
function placeTip(hit, ll) {
  const t = hit.getTooltip(), el = t && t.getElement();
  if (!el) return;
  const cp = map.latLngToContainerPoint(ll), sz = map.getSize();
  const h = el.offsetHeight, w = el.offsetWidth;
  /* 卡片较多时提示框很高：顶部放不下就翻到光标下方，水平方向夹在视口内 */
  const dir = cp.y - h - 14 >= 0 ? "top" : "bottom";
  const half = w / 2 + 6;
  let dx = 0;
  if (cp.x - half < 0) dx = half - cp.x;
  else if (cp.x + half > sz.x) dx = sz.x - half - cp.x;
  t.options.direction = dir;
  t.options.offset = [dx, dir === "bottom" ? 10 : -8];
  t.update();
}
function routeTipHTML(a, b, flights) {
  const fs = [...flights].sort((x, y) => x.date.localeCompare(y.date) || x.num.localeCompare(y.num));
  const cards = fs.map(f => {
    const al = airlineInfo(f.airline, f.airlineName);
    const delay = f.arrDelayMin != null ? `<span class="tc-delay ${delayClass(f.arrDelayMin)}">${fmtDelay(f.arrDelayMin)}</span>` : "";
    const ac = aircraftShort(f.aircraft);
    const acChip = ac ? `<span class="tc-ac" title="${esc(f.aircraft)}">${esc(ac)}</span>` : "";
    return `<div class="tip-card" style="--c:var(--al-${al.code}, ${al.color})">
      <div class="tc-head">${airlineLogoHTML(al.code)}<b>${esc(String(f.num ?? "").trim())}</b><span class="tc-date">${esc(f.date)}</span></div>
      <div class="tc-meta${delay ? " has-delay" : ""}"><span class="tc-times">${esc(f.depTime || "--:--")} → ${esc(f.arrTime || "--:--")} · ${fmtDurationShort(f.durationMin)}</span>${delay}${acChip}</div>
    </div>`;
  }).join("");
  return `<div class="tip-route"><b>${esc(a.code)} ⟶ ${esc(b.code)}</b><span>${tr("{0} → {1} · {2} 段 · 单程 {3} km", esc(a.city), esc(b.city), fs.length, fmtKm(fs[0].distanceKm || 0))}</span></div><div class="tip-grid">${cards}</div>`;
}

/* 航司色以 CSS 变量下发（--al-CODE / --al2-CODE）：取色器拖动只更新变量，
   航迹/图例/日志/统计/抽屉全部即时换色，无需重建任何 DOM */
function syncAirlineVars(code) {
  const codes = code ? [code] : [...new Set([
    ...Object.keys(AIRLINES), ...Object.keys(state.customAirlines || {}),
    ...Object.keys(state.airlineColors || {}), ...Object.keys(state.airlineColors2 || {})])];
  const root = document.documentElement.style;
  for (const c of codes) {
    const al = airlineInfo(c);
    root.setProperty(`--al-${c}`, al.color);
    root.setProperty(`--al2-${c}`, al.color2 || al.color);
    if (code && offlineGlobe) offlineGlobe.updateAirline(al);
  }
}

function airportTipHTML(ap, code, count) {
  return `<b>${esc(code)}</b> · ${esc(ap.city)}<br><span class="tip-sub">${tr("{0} · 起降 {1} 次", esc(ap.name), count)}</span>`;
}

function globeTooltip({ type, item }) {
  return type === "route"
    ? routeTipHTML(item.a, item.b, item.flights)
    : airportTipHTML(item, item.code, item.count);
}

function selectGlobeFeature({ type, item }) {
  if (type === "route") openMapDrawer(item.a.code, item.b.code);
  else openMapDrawer(item.code);
}

function clearMapSelection() {
  if (drawerList) closeDrawer();
  window.flightPanel?.clear();
}

function mapFlights() {
  return window.flightPanel?.flights() ?? state.flights;
}

function renderMapRoutes() {
  if (!currentBasemap) return;
  const offline = currentBasemap === DEFAULT_BASEMAP;
  if (offline ? !offlineGlobe : !routeLayer) return;
  const aps = getAirports();
  const visits = {}, visibleVisits = {};
  const pairs = {};
  for (const f of mapFlights()) {
    const a = aps[f.dep], b = aps[f.arr];
    if (!a || !b) continue;
    visits[f.dep] = (visits[f.dep] || 0) + 1;
    visits[f.arr] = (visits[f.arr] || 0) + 1;
    const al = airlineInfo(f.airline, f.airlineName);
    if (hiddenAirlines.has(al.code)) continue;
    visibleVisits[f.dep] = (visibleVisits[f.dep] || 0) + 1;
    visibleVisits[f.arr] = (visibleVisits[f.arr] || 0) + 1;
    const k = [f.dep, f.arr].sort().join("-");
    const p = pairs[k] || (pairs[k] = { a, b, flights: [], counts: {} });
    p.flights.push(f);
    (p.counts[al.code] || (p.counts[al.code] = { al, n: 0 })).n++;
  }

  if (offline) {
    const pins = counts => Object.entries(counts)
      .map(([code, count]) => ({ ...aps[code], code, count }))
      .sort((a, b) => b.count - a.count || a.code.localeCompare(b.code));
    offlineGlobe.setData(Object.values(pairs).map(({ a, b, flights, counts }) => ({
      a, b, flights, points: greatCirclePoints(a, b, 96), total: flights.length,
      colors: Object.values(counts).sort((x, y) => y.n - x.n)
    })), pins(visibleVisits), pins(visits));
    return;
  }
  routeLayer.clearLayers();
  airportLayer.clearLayers();
  /* 低缩放级别可见多个世界，按 ±360° 渲染必要的矢量副本。 */
  const worldWidthPx = 256 * Math.pow(2, map.getZoom());
  const copies = Math.ceil(map.getSize().x / (2 * worldWidthPx));
  const shift = (pts, k) => k === 0 ? pts : pts.map(p => L.latLng(p.lat, p.lng + 360 * k));
  for (const { a, b, flights, counts } of Object.values(pairs)) {
    const total = flights.length;
    const order = Object.values(counts).sort((x, y) => y.n - x.n);
    const base = routeArcPoints(a, b);
    const z = map.getZoom();
    const P = base.map(p => map.project(p, z));
    let arcLen = 0;
    for (let i = 1; i < P.length; i++) arcLen += Math.hypot(P[i].x - P[i - 1].x, P[i].y - P[i - 1].y);
    /* 比例交替交给 stroke-dasharray 原生重复：每航司一条路径（双色两条平行），路径数与缩放无关；
       单元整除弧长保证总色长比精确等于航班数比；pathLength 归一化使平行双线色段边界对齐 */
    const unit = arcLen / Math.max(1, Math.round(arcLen / 34));
    const tip = routeTipHTML(a, b, flights);
    for (let k = -copies; k <= copies; k++) {
      const glow = L.polyline(shift(base, k), { color: order[0].al.color, weight: 9, opacity: .14, interactive: false, className: "route-glow" });
      glow.addTo(routeLayer);
      glow.getElement().style.stroke = `var(--al-${order[0].al.code}, ${order[0].al.color})`;
      const dashes = [];
      let off = 0;
      const addLane = (pts, c, slot, len, w0, w1, o0) => {
        /* noClip+smoothFactor:0 保证渲染长度==pathLength 基准：默认裁剪会把视口外路径截断，
           使 dash 按 实际长/pathLength 缩放到亚像素，放大时双色混成一条淡线 */
        const ly = L.polyline(shift(pts, k), {
          color: slot === 2 ? c.al.color2 : c.al.color, weight: w0, opacity: o0, interactive: false, className: "route-line",
          dashArray: `${len} ${unit - len}`, dashOffset: -off, noClip: true, smoothFactor: 0
        });
        ly.addTo(routeLayer);
        const el = ly.getElement();
        el.setAttribute("pathLength", arcLen);
        el.style.stroke = slot === 2 ? `var(--al2-${c.al.code}, ${c.al.color2})` : `var(--al-${c.al.code}, ${c.al.color})`;
        dashes.push({ ly, w0, w1, o0 });
      };
      for (const c of order) {
        const len = (c.n / total) * unit;
        /* 双主题色：两条紧挨平行线（屏幕空间 ±1.2px）；单色线宽 = 双色总宽，合并航线粗细统一 */
        if (c.al.color2) {
          addLane(offsetArc(base, -1.2), c, 1, len, 2.4, 3.4, .9);
          addLane(offsetArc(base, 1.2), c, 2, len, 2.4, 3.4, .9);
        } else {
          addLane(base, c, 1, len, 4.8, 6.8, .88);
        }
        off += len;
      }
      /* 透明宽命中线承载悬停/点击：pointer-events:stroke 见 styles.css，避免色段交界处提示框闪烁 */
      const hit = L.polyline(shift(base, k), { color: "#fff", weight: 12, opacity: 0, bubblingMouseEvents: false, className: "route-hit" });
      hit.bindTooltip(tip, { sticky: true, opacity: 1, className: "flight-tip tip-multi lg lg--thin", direction: "top", offset: [0, -8] });
      hit.on("mouseover", e => { dashes.forEach(d => d.ly.setStyle({ weight: d.w1, opacity: 1 })); glow.setStyle({ opacity: .3 }); placeTip(hit, e.latlng); });
      hit.on("mousemove", e => placeTip(hit, e.latlng));
      hit.on("mouseout", () => { dashes.forEach(d => d.ly.setStyle({ weight: d.w0, opacity: d.o0 })); glow.setStyle({ opacity: .14 }); });
      hit.on("click", () => {
        hit.closeTooltip();
        openMapDrawer(a.code, b.code);
      });
      hit.addTo(routeLayer);
    }
  }

  for (const [code, count] of Object.entries(visibleVisits)) {
    const ap = aps[code];
    if (!ap) continue;
    const size = Math.min(8 + count * 2.2, 20);
    const tip = airportTipHTML(ap, code, count);
    for (let k = -copies; k <= copies; k++) {
      const marker = L.marker([ap.lat, ap.lon + 360 * k], {
        icon: L.divIcon({
          className: "ap-dot",
          html: `<div class="ap-ring"></div><div class="ap-core"></div>`,
          iconSize: [size, size], iconAnchor: [size / 2, size / 2]
        })
      });
      marker.bindTooltip(tip, { opacity: 1, className: "flight-tip lg lg--thin", direction: "top", offset: [0, -6] });
      marker.on("click", () => {
        marker.closeTooltip();
        openMapDrawer(code);
      });
      marker.addTo(airportLayer);
    }
  }
}

function allRouteBounds() {
  const aps = getAirports();
  const pts = [];
  for (const f of mapFlights()) {
    const a = aps[f.dep], b = aps[f.arr];
    if (a && b) pts.push([a.lat, a.lon], [b.lat, b.lon]);
  }
  return pts.length ? L.latLngBounds(pts) : null;
}
function fitAllRoutes(animate = true) {
  if (currentBasemap === DEFAULT_BASEMAP) { offlineGlobe?.fit(); return; }
  const b = allRouteBounds();
  if (b && map) map.fitBounds(b, { padding: [46, 46], animate });
}
function focusFlightOnMap(a, b) {
  const points = greatCirclePoints(a, b, 80);
  if (currentBasemap === DEFAULT_BASEMAP) {
    if (offlineGlobe) { offlineGlobe.resize(); offlineGlobe.fit(points); }
  } else map?.fitBounds(L.latLngBounds(points), { padding: [70, 70] });
}
$("btn-fit").addEventListener("click", () => fitAllRoutes(true));

const hudLabels = ["段航程", "总距离 KM", "总时长 H"];
function renderHUD() {
  const flights = mapFlights();
  const totalKm = flights.reduce((s, f) => s + (f.distanceKm || 0), 0);
  const totalMin = flights.reduce((s, f) => s + (f.durationMin || 0), 0);
  const hud = $("map-hud");
  if (!hud.querySelector(".hud-chip")) {
    hud.innerHTML = hudLabels.map(lab =>
      `<div class="hud-chip"><span class="hud-num"></span><span class="hud-lab">${tr(lab)}</span></div>`).join("");
  }
  const nums = hud.querySelectorAll(".hud-num");
  nums[0].textContent = flights.length;
  nums[1].textContent = fmtKm(totalKm);
  nums[2].textContent = (totalMin / 60).toFixed(1);
}

function renderLegend() {
  const counts = {};
  for (const f of state.flights) {
    const al = airlineInfo(f.airline, f.airlineName);
    counts[al.code] = counts[al.code] || { ...al, n: 0 };
    counts[al.code].n++;
  }
  const list = Object.values(counts).sort((a, b) => b.n - a.n);
  $("map-legend").innerHTML = list.map(al => `
    <button class="legend-chip ${hiddenAirlines.has(al.code) ? "off" : ""}" data-al="${esc(al.code)}" style="--c:var(--al-${al.code}, ${al.color});--c2:var(--al2-${al.code}, ${al.color2 || al.color})" title="${tr("点击显示/隐藏该航司航线")}">
      <i></i>${esc(al.short)}<small>${al.n}</small>
    </button>`).join("");
  document.querySelectorAll(".legend-chip").forEach(chip => chip.addEventListener("click", () => {
    const code = chip.dataset.al;
    hiddenAirlines.has(code) ? hiddenAirlines.delete(code) : hiddenAirlines.add(code);
    chip.classList.toggle("off", hiddenAirlines.has(code));
    renderMapRoutes();
  }));
}

/* ============ 日志列表 ============ */
function cabinClass(cabin) {
  if (cabin === "商务舱") return "biz";
  if (cabin === "头等舱") return "first";
  if (cabin === "超级经济舱") return "prem";
  return "";
}
function arcSVG(al) {
  const c = `var(--al-${al.code}, ${al.color})`;
  return `<svg viewBox="0 0 100 24" preserveAspectRatio="none" aria-hidden="true">
    <path d="M3 20 Q50 -6 97 20" fill="none" style="stroke:${c}" stroke-width="1.4" stroke-dasharray="4 4" opacity=".75" vector-effect="non-scaling-stroke"/>
    <circle cx="3" cy="20" r="2.2" style="fill:${c}"/><circle cx="97" cy="20" r="2.2" style="fill:${c}"/></svg>`;
}

function matchesRoute(f, a, b) {
  return (f.dep === a && f.arr === b) || (f.dep === b && f.arr === a);
}

function newestFlightFirst(a, b) {
  return b.date.localeCompare(a.date) || (b.depTime || "").localeCompare(a.depTime || "");
}

function filteredFlights(filters = logFilters) {
  const aps = getAirports();
  let list = state.flights.slice();
  const q = filters.q.trim().toLowerCase();
  const routeQuery = /^([a-z0-9]{3,4})\s*↔\s*([a-z0-9]{3,4})$/.exec(q);
  if (routeQuery) {
    const a = routeQuery[1].toUpperCase(), b = routeQuery[2].toUpperCase();
    list = list.filter(f => matchesRoute(f, a, b));
  } else if (q) {
    list = list.filter(f => {
      const al = airlineInfo(f.airline, f.airlineName);
      const da = aps[f.dep], aa = aps[f.arr];
      const hay = [f.num, f.airline, al.name, al.short, f.dep, f.arr, f.aircraft, f.reg, f.note, f.seat,
        da ? da.city + da.name : "", aa ? aa.city + aa.name : ""].join(" ").toLowerCase();
      return hay.includes(q);
    });
  }
  if (filters.airline) list = list.filter(f => airlineInfo(f.airline, f.airlineName).name === filters.airline);
  if (filters.year) list = list.filter(f => f.date.startsWith(filters.year));
  const cmp = {
    "date-desc": newestFlightFirst,
    "date-asc": (a, b) => a.date.localeCompare(b.date) || (a.depTime || "").localeCompare(b.depTime || ""),
    "dur-desc": (a, b) => (b.durationMin || 0) - (a.durationMin || 0),
    "dist-desc": (a, b) => (b.distanceKm || 0) - (a.distanceKm || 0)
  }[filters.sort];
  return list.sort(cmp);
}

function renderLogToolbarOptions() {
  const airlineSel = $("log-airline"), yearSel = $("log-year");
  const alNames = [...new Set(state.flights.map(f => airlineInfo(f.airline, f.airlineName).name))].sort();
  const years = [...new Set(state.flights.map(f => f.date.slice(0, 4)))].sort().reverse();
  airlineSel.innerHTML = `<option value="">${tr("全部航空公司")}</option>` + alNames.map(n =>
    `<option ${logFilters.airline === n ? "selected" : ""}>${esc(n)}</option>`).join("");
  yearSel.innerHTML = `<option value="">${tr("全部年份")}</option>` + years.map(y =>
    `<option value="${y}" ${logFilters.year === y ? "selected" : ""}>${tr("{0} 年", y)}</option>`).join("");
}

function renderLog() {
  renderLogToolbarOptions();
  const aps = getAirports();
  const list = filteredFlights();
  $("log-count").textContent = tr("{0} / {1} 段", list.length, state.flights.length);
  const root = $("flight-list");
  if (!list.length) {
    root.innerHTML = `<div class="empty-state"><div class="empty-icon">✈</div><h3>${state.flights.length ? tr("没有匹配的航班") : tr("还没有飞行记录")}</h3><p>${state.flights.length ? tr("换个关键词或筛选条件试试。") : tr("点击右上角「记录航班」，开启你的航迹。")}</p></div>`;
    return;
  }
  root.innerHTML = list.map((f, i) => {
    const al = airlineInfo(f.airline, f.airlineName);
    const da = aps[f.dep], aa = aps[f.arr];
    const [y, m, d] = f.date.split("-");
    return `<article class="flight-row lg lg--lite" data-id="${esc(f.id)}" style="--c:var(--al-${al.code}, ${al.color})" tabindex="0" role="button" aria-label="${tr("查看 {0} 详情", esc(f.num))}">
      <div class="fr-date"><b>${+d}</b><span>${y}-${m}</span><em>${weekdayCN(f.date)}</em></div>
      <div class="fr-flight">
        <span class="fr-numline">${airlineLogoHTML(f.airline)}<span class="fr-num">${esc(f.num)}</span></span>
        <span class="airline-chip"><i style="--c:var(--al-${al.code}, ${al.color})"></i>${esc(al.short)}</span>
      </div>
      <div class="fr-route">
        <div class="fr-ap"><b>${esc(f.dep)}</b><span>${esc(da ? da.city : tr("未知机场"))}</span></div>
        <div class="fr-arc">${arcSVG(al)}</div>
        <div class="fr-ap arr"><b>${esc(f.arr)}</b><span>${esc(aa ? aa.city : tr("未知机场"))}</span></div>
      </div>
      <div class="fr-meta"><b>${esc(f.aircraft || "—")}</b><span class="mono">${esc(f.reg || "")}</span><span class="cabin-tag ${cabinClass(f.cabin)}">${esc(tr(f.cabin || "经济舱"))}</span></div>
      <div class="fr-nums"><span class="dur">${fmtDurationShort(f.durationMin)}</span><span class="dist">${fmtKm(f.distanceKm)} km</span>${f.arrDelayMin != null ? `<span class="delay-tag ${delayClass(f.arrDelayMin)}">${fmtDelay(f.arrDelayMin)}</span>` : ""}</div>
      <span class="fr-caret">›</span>
    </article>`;
  }).join("");
  root.querySelectorAll(".flight-row").forEach(row => {
    row.addEventListener("click", () => openDrawer(row.dataset.id));
    row.addEventListener("keydown", e => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); openDrawer(row.dataset.id); } });
  });
}

$("log-search").addEventListener("input", e => { logFilters.q = e.target.value; renderLog(); });
$("log-airline").addEventListener("change", e => { logFilters.airline = e.target.value; renderLog(); });
$("log-year").addEventListener("change", e => { logFilters.year = e.target.value; renderLog(); });
$("log-sort").addEventListener("change", e => { logFilters.sort = e.target.value; renderLog(); });

/* ============ 统计 ============ */
function renderStatsView() {
  $("stats-root").innerHTML = renderStats(mapFlights(), getAirports());
}

/* ============ 详情抽屉 ============ */
// 一个机场列出全部进出港航班，两个机场只列出往返航班。
function openMapDrawer(a, b = null) {
  if (window.flightPanel) return window.flightPanel.select(a, b);
  if (drawerList) { closeDrawer(); return; }
  offlineGlobe?.hideTip();
  drawerList = { a, b, scrollTop: 0 };
  renderMapDrawer();
}

function matchesMapDrawer(f, { a, b }) {
  const matches = b ? matchesRoute(f, a, b) : f.dep === a || f.arr === a;
  return matches && !hiddenAirlines.has(airlineInfo(f.airline, f.airlineName).code);
}

function drawerHeadingHTML(titleHTML, subtitle, summary) {
  const detail = !!drawerFlightId;
  return `<header class="drawer-heading">
    <div class="drawer-top">
      <h2${detail ? ' class="drawer-flight"' : ""}>${titleHTML}</h2>
      ${detail && drawerList ? `<button class="btn-icon lg lg--thin" data-lg-lens id="drawer-back" aria-label="${tr("返回航班列表")}" title="${tr("返回航班列表")}">‹</button>` : ""}
      <button class="btn-icon lg lg--thin" data-lg-lens id="drawer-close" aria-label="${tr("关闭{0}", detail ? tr("航班详情") : tr("航班列表"))}">✕</button>
    </div>
    <div class="drawer-subtitle">${esc(subtitle)}</div>
    <div class="drawer-summary">${esc(summary)}</div>
  </header>`;
}

function routeTicketHTML(f) {
  const al = airlineInfo(f.airline, f.airlineName);
  const delay = f.arrDelayMin == null ? "" :
    `<span class="delay-tag ${delayClass(f.arrDelayMin)}">${fmtDelay(f.arrDelayMin)}</span>`;
  const time = f.durationMin ? fmtDurationShort(f.durationMin) : "";
  const distance = f.distanceKm == null ? "" : fmtKm(f.distanceKm) + " km";
  const equipment = [f.reg, f.aircraft, tr(f.cabin), f.seat].filter(Boolean).join(" · ");
  return `<button type="button" class="route-ticket drawer-card lg lg--thin" data-lg-lens data-id="${esc(f.id)}"
      style="--c:var(--al-${al.code}, ${al.color})">
    <span class="rt-head">${airlineLogoHTML(f.airline)}<b>${esc(String(f.num ?? "").trim())}</b>
      <span>${esc(al.short)}</span><time>${esc(f.date)} · ${weekdayCN(f.date)}</time></span>
    <span class="rt-journey">
      <span><b>${esc(f.dep)}</b>${esc(f.depTime || "—")}</span>
      <span class="rt-arc">${arcSVG(al)}<span>${[time, distance].filter(Boolean).join(" · ")}</span></span>
      <span><b>${esc(f.arr)}</b>${esc(f.arrTime || "—")}</span>
    </span>
    <span class="rt-foot"><span>${esc(equipment || tr("航班详情"))}</span>${delay}<span class="fr-caret" aria-hidden="true">›</span></span>
  </button>`;
}

function renderMapDrawer() {
  const { a, b, scrollTop } = drawerList;
  const aps = getAirports();
  const flights = mapFlights().filter(f => matchesMapDrawer(f, drawerList)).sort(newestFlightFirst);
  if (!flights.length || !aps[a] || (b && !aps[b])) { closeDrawer(); return; }
  const selected = drawerFlightId || document.activeElement?.closest(".route-ticket")?.dataset.id;
  drawerFlightId = null;
  let heading;
  if (b) {
    const count = new Set(flights.map(f => f.airline)).size;
    drawerEl.setAttribute("aria-label", tr("{0} 往返 {1} 的航班", a, b));
    heading = drawerHeadingHTML(`${esc(a)} <span>↔</span> ${esc(b)}`, `${aps[a].city} ↔ ${aps[b].city}`,
      tr("{0} 段航班 · {1} 家航司 · 单程 {2} km", flights.length, count, fmtKm(flights[0].distanceKm)));
  } else {
    const departures = flights.filter(f => f.dep === a).length;
    const arrivals = flights.filter(f => f.arr === a).length;
    drawerEl.setAttribute("aria-label", tr("{0} 进出港航班", a));
    heading = drawerHeadingHTML(esc(a), aps[a].name || aps[a].city,
      tr("{0} 段航班 · 出发 {1} 段 · 到达 {2} 段", flights.length, departures, arrivals));
  }
  drawerContent.style.removeProperty("--c");
  drawerContent.innerHTML = `${heading}
    <div class="drawer-body route-list">${flights.map(routeTicketHTML).join("")}</div>`;
  const list = drawerContent.querySelector(".route-list");
  $("drawer-close").onclick = closeDrawer;
  list.onclick = event => {
    const ticket = event.target.closest(".route-ticket");
    if (!ticket) return;
    drawerList.scrollTop = list.scrollTop;
    openDrawer(ticket.dataset.id);
  };
  springDrawerOpen();
  list.scrollTop = scrollTop;
  const previous = selected && Array.from(list.children).find(el => el.dataset.id === selected);
  (previous || $("drawer-close")).focus({ preventScroll: true });
}

function arrDayOffset(f, aps) {
  const da = aps[f.dep], aa = aps[f.arr];
  if (!da || !aa) return 0;
  const depUTC = localToUTC(f.date, f.depTime, da.tz);
  let arrUTC = localToUTC(f.date, f.arrTime, aa.tz);
  if (isNaN(depUTC) || isNaN(arrUTC)) return 0;
  while (arrUTC <= depUTC) arrUTC += 86400000;
  const depLocal = Date.parse(`${f.date}T${f.depTime}:00Z`);
  const arrOff = typeof aa.tz === "number" ? aa.tz * 60 : tzOffsetMinutes(aa.tz, arrUTC);
  const arrLocal = arrUTC + arrOff * 60000;
  return Math.round((Math.floor(arrLocal / 86400000) - Math.floor(depLocal / 86400000)));
}

function openDrawer(id) {
  const f = state.flights.find(x => x.id === id);
  if (!f) return;
  drawerFlightId = id;
  const aps = getAirports();
  const al = airlineInfo(f.airline, f.airlineName);
  const da = aps[f.dep], aa = aps[f.arr];
  const dayOff = arrDayOffset(f, aps);
  const aircraftFields = drawerList
    ? [[tr("机号"), f.reg], [tr("机型"), f.aircraft]]
    : [[tr("机型"), f.aircraft], [tr("机号"), f.reg]];
  drawerEl.setAttribute("aria-label", tr("航班详情"));
  drawerContent.style.setProperty("--c", `var(--al-${al.code}, ${al.color})`);
  drawerContent.innerHTML = `
    ${drawerHeadingHTML(airlineLogoHTML(f.airline) + esc(f.num),
      al.name + (al.code && al.code !== al.name ? " · " + al.code : ""),
      `${fmtDateCN(f.date)} · ${weekdayCN(f.date)}`)}
    <div class="drawer-body">
      <div class="drawer-card lg lg--thin" data-lg-lens>
        <div class="drawer-route">
          <div class="dr-ap"><b>${esc(f.dep)}</b><span>${esc(da ? da.city : tr("未知机场"))}</span><small>${esc(da ? da.name : "")}</small></div>
          <div class="dr-arc">
            <svg viewBox="0 0 100 44" preserveAspectRatio="none" aria-hidden="true">
              ${al.color2 ? `<path d="M5 38 Q50 -12 95 38" transform="translate(0 -1.2)" fill="none" style="stroke:var(--al-${al.code}, ${al.color})" stroke-width="1.4" stroke-dasharray="5 5" opacity=".85" vector-effect="non-scaling-stroke"/>
              <path d="M5 38 Q50 -12 95 38" transform="translate(0 1.2)" fill="none" style="stroke:var(--al2-${al.code}, ${al.color2})" stroke-width="1.4" stroke-dasharray="5 5" opacity=".85" vector-effect="non-scaling-stroke"/>` : `<path d="M5 38 Q50 -12 95 38" fill="none" style="stroke:var(--al-${al.code}, ${al.color})" stroke-width="2.8" stroke-dasharray="5 5" opacity=".85" vector-effect="non-scaling-stroke"/>`}
              <circle cx="5" cy="38" r="2.6" style="fill:var(--al-${al.code}, ${al.color})"/><circle cx="95" cy="38" r="2.6" style="fill:var(--al2-${al.code}, ${al.color2 || al.color})"/>
            </svg>
          </div>
          <div class="dr-ap arr"><b>${esc(f.arr)}</b><span>${esc(aa ? aa.city : tr("未知机场"))}</span><small>${esc(aa ? aa.name : "")}</small></div>
        </div>
        <div class="drawer-times">
          <div>${esc(f.depTime || "—")}<small>${tr("计划起飞 · 当地 {0}", da ? fmtUTCOffset(da.tz, f.date) : "")}</small>
            ${f.depTimeAct ? `<span class="act-line ${delayClass(f.depDelayMin)}">${tr("实际 {0} · {1}", esc(f.depTimeAct), fmtDelay(f.depDelayMin))}</span>` : ""}</div>
          <div class="arr">${esc(f.arrTime || "—")}${dayOff > 0 ? `<sup style="color:var(--amber)"> ${tr("+{0}天", dayOff)}</sup>` : ""}<small>${tr("计划到达 · 当地 {0}", aa ? fmtUTCOffset(aa.tz, f.date) : "")}</small>
            ${f.arrTimeAct ? `<span class="act-line ${delayClass(f.arrDelayMin)}">${tr("实际 {0} · {1}", esc(f.arrTimeAct), fmtDelay(f.arrDelayMin))}</span>` : ""}</div>
        </div>
      </div>
      <div class="drawer-chips">
        <div class="d-chip amber lg lg--thin" data-lg-lens><b>${fmtDuration(f.durationMin)}</b>${tr("计划时长")}</div>
        ${f.actualDurationMin != null ? `<div class="d-chip magenta lg lg--thin" data-lg-lens><b>${fmtDuration(f.actualDurationMin)}</b>${tr("实际时长")}</div>` : ""}
        <div class="d-chip green lg lg--thin" data-lg-lens><b>${fmtKm(f.distanceKm)} km</b>${tr("大圆距离")}</div>
        <div class="d-chip lg lg--thin" data-lg-lens><b>${esc(tr(f.cabin || "经济舱"))}</b>${f.seat ? tr("座位 ") + esc(f.seat) : tr("舱位")}</div>
      </div>
      <div class="drawer-fields drawer-card lg lg--thin" data-lg-lens>
        ${aircraftFields.map(([label, value]) =>
          `<div class="df"><span>${label}</span><b>${esc(value || "—")}</b></div>`).join("")}
        <div class="df"><span>${tr("出发国家/地区")}</span><b>${esc(da ? countryName(da) : "—")}</b></div>
        <div class="df"><span>${tr("到达国家/地区")}</span><b>${esc(aa ? countryName(aa) : "—")}</b></div>
      </div>
      ${f.note ? `<div class="drawer-note drawer-card lg lg--thin" data-lg-lens>${esc(f.note)}</div>` : ""}
      <div class="drawer-actions">
        <button class="btn-accent lg lg--thin" data-lg-lens id="drawer-map">${tr("在地图上查看")}</button>
        <button class="btn-ghost lg lg--thin" data-lg-lens id="drawer-edit">${tr("编辑")}</button>
        <button class="btn-danger lg lg--thin" data-lg-lens id="drawer-del">${tr("删除")}</button>
      </div>
    </div>`;
  springDrawerOpen();
  if (drawerList) $("drawer-back").onclick = renderMapDrawer;
  ($("drawer-back") || $("drawer-close")).focus({ preventScroll: true });
  $("drawer-close").onclick = closeDrawer;
  $("drawer-edit").onclick = () => { closeDrawer(); openFlightModal(f.id); };
  $("drawer-del").onclick = () => deleteFlight(f.id);
  $("drawer-map").onclick = () => {
    closeDrawer();
    switchView("map");
    const a = aps[f.dep], b = aps[f.arr];
    if (a && b) {
      setTimeout(() => { if (currentView === "map") focusFlightOnMap(a, b); }, 120);
    } else {
      toast(tr("该航段缺少机场坐标，无法在地图上定位"), "error");
    }
  };
}
// Both maps distinguish taps from drags themselves, including synthetic clicks after a pan.
document.addEventListener("click", e => {
  if (!drawerList || drawerEl.contains(e.target)) return;
  if (e.target.closest("#offline-map, #map") && !e.target.closest(".leaflet-control")) return;
  closeDrawer();
}, true);
$("drawer-scrim").addEventListener("click", closeDrawer);

function deleteFlight(id) {
  const idx = state.flights.findIndex(f => f.id === id);
  if (idx < 0) return;
  const [removed] = state.flights.splice(idx, 1);
  state.deleted = state.deleted || {};
  state.deleted[id] = new Date().toISOString();
  saveState(state);
  closeDrawer();
  renderAll();
  toast(tr("已删除 {0} · {1}→{2}", removed.num, removed.dep, removed.arr), "success", {
    label: tr("撤销"),
    fn: () => {
      delete state.deleted[id];
      removed.updatedAt = new Date().toISOString();
      state.flights.splice(Math.min(idx, state.flights.length), 0, removed);
      saveState(state);
      renderAll();
      toast(tr("已恢复该航段"), "info");
    }
  });
}

/* ============ 记录 / 编辑弹窗 ============ */
function openFlightModal(id = null) {
  editingId = id;
  const f = id ? state.flights.find(x => x.id === id) : null;
  $("flight-modal-title").textContent = f ? tr("编辑航班 · {0}", f.num) : tr("记录航班");
  $("btn-save-flight").textContent = f ? tr("保存修改") : tr("保存航段");
  $("lookup-status").className = "lookup-status";
  $("lookup-status").textContent = "";
  const today = new Date().toISOString().slice(0, 10);
  $("lk-num").value = f ? f.num : "";
  $("lk-date").value = f ? f.date : today;
  updateLookupSrc();
  $("f-num").value = f ? f.num : "";
  $("f-date").value = f ? f.date : today;
  const al = f ? airlineInfo(f.airline, f.airlineName) : null;
  const alDb = getAirlines();
  $("f-airline").value = f ? (alDb[f.airline] ? `${f.airline} · ${alDb[f.airline].name}` : (f.airlineName || f.airline)) : "";
  alPanelCode = null;
  updateAirlinePanel();
  renderThemeRow();
  $("f-aircraft").value = f ? f.aircraft || "" : "";
  $("f-reg").value = f ? f.reg || "" : "";
  $("f-cabin").value = f && f.cabin ? f.cabin : "经济舱";
  $("f-dep").value = f ? f.dep : "";
  $("f-arr").value = f ? f.arr : "";
  $("f-deptime").value = f ? f.depTime || "" : "";
  $("f-arrtime").value = f ? f.arrTime || "" : "";
  $("f-deptime-act").value = f ? f.depTimeAct || "" : "";
  $("f-arrtime-act").value = f ? f.arrTimeAct || "" : "";
  $("f-seat").value = f ? f.seat || "" : "";
  $("f-note").value = f ? f.note || "" : "";
  for (const side of ["dep", "arr"]) {
    const code = f ? f[side] : "";
    const custom = state.customAirports[code];
    $(`f-${side}-name`).value = custom ? custom.name : "";
    $(`f-${side}-lat`).value = custom ? custom.lat : "";
    $(`f-${side}-lon`).value = custom ? custom.lon : "";
    $(`f-${side}-tz`).value = custom ? custom.tz : "";
    updateCustomVisibility(side);
    $(`ac-${side}`).classList.remove("show");
  }
  updatePreview();
  openModalMotion($("flight-modal"));
  setTimeout(() => $(f ? "f-num" : "lk-num").focus(), 80);
}
document.querySelectorAll("[data-close]").forEach(btn => btn.addEventListener("click", () => closeModal(btn.dataset.close)));
document.querySelectorAll(".modal-wrap").forEach(wrap => wrap.addEventListener("mousedown", e => {
  if (e.target === wrap) closeModal(wrap.id);
}));
$("btn-add").addEventListener("click", () => openFlightModal());

/* 航空公司 datalist 与自定义航司 */
const getAirlines = () => ({ ...localizedAirlines(), ...state.customAirlines });
function renderAirlineList() {
  $("airline-list").innerHTML = Object.entries(getAirlines()).map(([code, a]) =>
    `<option value="${code} · ${a.name}">`).join("");
}
renderAirlineList();

function parseAirlineInput(v) {
  const s = (v || "").trim();
  if (!s) return { code: "", name: "" };
  const db = getAirlines();
  const m = s.match(/^([A-Za-z0-9]{2})\s*[·\-—]?\s*(.*)$/);
  if (m && db[m[1].toUpperCase()]) return { code: m[1].toUpperCase(), name: db[m[1].toUpperCase()].name };
  const up = s.toUpperCase();
  if (db[up]) return { code: up, name: db[up].name };
  for (const [code, a] of Object.entries(db)) {
    if (a.name === s || a.short === s) return { code, name: a.name };
  }
  if (m) return { code: m[1].toUpperCase(), name: m[2] || m[1].toUpperCase() };
  return { code: s.slice(0, 2).toUpperCase(), name: s };
}

let alPanelCode = null;
function selectAlColor(color) {
  $("custom-al").dataset.color = color;
  document.querySelectorAll(".al-swatch").forEach(b => b.classList.toggle("active", b.dataset.color === color));
  $("al-color-custom").value = color;
}
function updateAirlinePanel() {
  const panel = $("custom-al");
  const raw = $("f-airline").value.trim();
  const { code, name } = parseAirlineInput(raw);
  const db = getAirlines();
  const existingKey = code && state.customAirlines[code] ? code : null;
  if (!raw || (db[code] && !existingKey)) {
    panel.hidden = true;
    alPanelCode = null;
    return;
  }
  panel.hidden = false;
  const existing = existingKey ? state.customAirlines[existingKey] : null;
  const legacy = existingKey && !IATA_RE.test(existingKey);
  $("al-tip").textContent = legacy
    ? tr("「{0}」已收录但缺少二字码，补充后更新（既有记录将一并修正）：", existing.name)
    : existing
      ? tr("已收录的自定义航司 {0}，可修改后更新：", existingKey)
      : tr("未收录的航空公司{0}，请补充二字码后收录：", IATA_RE.test(code) ? " " + code : "");
  $("btn-add-airline").textContent = existing ? tr("更新航司") : tr("收录航司");
  const panelKey = existingKey || code;
  if (alPanelCode !== panelKey) {
    alPanelCode = panelKey;
    $("f-al-code").value = IATA_RE.test(code) ? code : "";
    $("f-al-name").value = existing ? existing.name : (name && name !== code ? name : "");
    $("f-al-short").value = existing && existing.short !== existing.name ? existing.short : "";
    selectAlColor(existing ? existing.color : airlineInfo(code, name).color);
  }
}
$("al-colors").innerHTML = FALLBACK_COLORS.map(c =>
  `<button type="button" class="al-swatch" data-color="${c}" style="--c:${c}" title="${c}"></button>`).join("") +
  `<input type="color" id="al-color-custom" class="al-color-custom" value="#38e1ff" title="${tr("自定义颜色")}">`;
document.querySelectorAll(".al-swatch").forEach(b =>
  b.addEventListener("click", () => selectAlColor(b.dataset.color)));
$("al-color-custom").addEventListener("input", e => selectAlColor(e.target.value));

/* 航司主题色：至多两个，覆盖该航司的航迹/徽标颜色，持久化于 state.airlineColors / airlineColors2。
   双主题色航司的航迹段渲染为两条紧挨的平行线（见 renderMapRoutes）。 */
let themeRowCode = null;
function themeSwatchesHTML(cur, customId) {
  return FALLBACK_COLORS.map(c =>
    `<button type="button" class="al-swatch ${c === cur ? "active" : ""}" data-color="${c}" style="--c:${c}" title="${c}"></button>`).join("") +
    `<input type="color" id="${customId}" class="al-color-custom" value="${cur}" title="${tr("自定义颜色")}">`;
}
function renderThemeRow() {
  const row = $("theme-row");
  const { code } = parseAirlineInput($("f-airline").value);
  if (!code) { row.hidden = true; themeRowCode = null; return; }
  row.hidden = false;
  themeRowCode = code;
  const cur = airlineInfo(code).color;
  const cur2 = (state.airlineColors2 || {})[code] || null;
  $("theme-colors").innerHTML = themeSwatchesHTML(cur, "theme-color-custom");
  $("theme-second").innerHTML = cur2
    ? `<span class="theme-lab">${tr("副色")}</span><div class="al-colors" id="theme-colors2">${themeSwatchesHTML(cur2, "theme-color2-custom")}</div>
       <button type="button" class="btn-ghost theme-reset" id="btn-second-remove">${tr("移除副色")}</button>`
    : `<button type="button" class="btn-ghost theme-reset" id="btn-second-add">${tr("＋ 副色")}</button>`;
  $("btn-theme-reset").hidden = !state.airlineColors[code] && !cur2;
}
function setThemeColor(color) {
  if (!themeRowCode) return;
  state.airlineColors[themeRowCode] = color;
  saveState(state);
  refreshThemeRow();
  syncAirlineVars(themeRowCode);
}
function setThemeColor2(color) {
  if (!themeRowCode) return;
  const had = !!(state.airlineColors2 || {})[themeRowCode];
  state.airlineColors2[themeRowCode] = color;
  saveState(state);
  /* 取色器 input 期间不能重建 DOM：原生色盘依附于 input 节点，重建会使其立即收起 */
  if (had) {
    refreshThemeRow();
    syncAirlineVars(themeRowCode);
  } else {
    renderThemeRow();
    renderAll();
  }
}
/* 原位刷新选中态/取色器值，保留 input 节点（系统色盘保持打开，直到用户点击空白处） */
function refreshThemeRow() {
  if (!themeRowCode) return;
  const cur = airlineInfo(themeRowCode).color;
  const cur2 = (state.airlineColors2 || {})[themeRowCode] || null;
  const sync = (root, c) => {
    root.querySelectorAll(".al-swatch").forEach(b => b.classList.toggle("active", b.dataset.color === c));
    const picker = root.querySelector(".al-color-custom");
    if (picker && picker.value !== c) picker.value = c;
  };
  sync($("theme-colors"), cur);
  if (cur2) sync($("theme-second"), cur2);
  $("btn-theme-reset").hidden = !state.airlineColors[themeRowCode] && !cur2;
}
$("theme-colors").addEventListener("click", e => {
  const b = e.target.closest(".al-swatch");
  if (b) setThemeColor(b.dataset.color);
});
$("theme-colors").addEventListener("input", e => {
  if (e.target.id === "theme-color-custom") setThemeColor(e.target.value);
});
$("theme-second").addEventListener("click", e => {
  if (!themeRowCode) return;
  const sw = e.target.closest(".al-swatch");
  if (sw) { setThemeColor2(sw.dataset.color); return; }
  if (e.target.closest("#btn-second-add")) {
    setThemeColor2(airlineInfo(themeRowCode).color === "#ff5d6c" ? "#38e1ff" : "#ff5d6c");
    return;
  }
  if (e.target.closest("#btn-second-remove")) {
    delete state.airlineColors2[themeRowCode];
    saveState(state);
    renderThemeRow();
    renderAll();
  }
});
$("theme-second").addEventListener("input", e => {
  if (e.target.id === "theme-color2-custom") setThemeColor2(e.target.value);
});
$("btn-theme-reset").addEventListener("click", () => {
  if (!themeRowCode) return;
  delete state.airlineColors[themeRowCode];
  delete state.airlineColors2[themeRowCode];
  saveState(state);
  renderThemeRow();
  renderAll();
});

$("f-airline").addEventListener("input", () => { updateAirlinePanel(); renderThemeRow(); updatePreview(); });
$("f-al-code").addEventListener("input", e => { e.target.value = e.target.value.toUpperCase().replace(/[^A-Z0-9]/g, ""); });
const IATA_RE = /^[A-Z0-9]{2}$/;
$("btn-add-airline").addEventListener("click", () => {
  const legacyKey = alPanelCode;
  const code = $("f-al-code").value.trim().toUpperCase();
  if (!IATA_RE.test(code)) { toast(tr("请填写两位字母或数字的二字码（如 JQ、3U）"), "error"); $("f-al-code").focus(); return; }
  if (AIRLINES[code]) { toast(tr("二字码 {0} 已内置，无需收录", code), "error"); return; }
  const name = $("f-al-name").value.trim();
  if (!name) { toast(tr("请填写航司名称"), "error"); $("f-al-name").focus(); return; }
  const short = $("f-al-short").value.trim() || name;
  const color = $("custom-al").dataset.color || airlineInfo(code, name).color;
  const isUpdate = !!state.customAirlines[code] || (legacyKey && legacyKey !== code && !!state.customAirlines[legacyKey]);
  if (legacyKey && legacyKey !== code && state.customAirlines[legacyKey]) {
    delete state.customAirlines[legacyKey];
    for (const f of state.flights) {
      if (f.airline === legacyKey) { f.airline = code; f.airlineName = name; }
    }
  }
  state.customAirlines[code] = { ...(state.customAirlines[code] || {}), name, short, color, custom: true };
  saveState(state);
  renderAirlineList();
  renderAll();
  const logoReq = NATIVE
    ? fetchLogoNative(code)
    : fetch("/api/logo-fetch", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code })
    }).then(r => r.json());
  logoReq.then(r => {
    if (r.ok && r.logo) {
      state.customAirlines[code] = { ...state.customAirlines[code], logo: r.logo };
      saveState(state);
    }
    if (r.ok && !r.cached) {
      renderAll();
      if (drawerFlightId) openDrawer(drawerFlightId);
    }
  }).catch(() => { /* 无 logo 时保留二字码徽标 */ });
  $("f-airline").value = `${code} · ${name}`;
  $("custom-al").hidden = true;
  alPanelCode = null;
  renderThemeRow();
  updatePreview();
  toast(`${isUpdate ? tr("已更新") : tr("已收录")} ${code} · ${name}`, "success");
});

/* 机场自动补全 */
function searchAirports(q) {
  const s = q.trim().toUpperCase();
  if (!s) return [];
  const all = getAirports();
  const out = [];
  for (const ap of Object.values(all)) {
    if (ap.code.startsWith(s) || ap.city.toUpperCase().includes(s) || ap.name.toUpperCase().includes(s) || ap.code === s) out.push(ap);
    if (out.length >= 40) break;
  }
  out.sort((a, b) => (b.code.startsWith(s) ? 1 : 0) - (a.code.startsWith(s) ? 1 : 0) || a.code.localeCompare(b.code));
  return out.slice(0, 8);
}

function setupAutocomplete(side) {
  const input = $(`f-${side}`), drop = $(`ac-${side}`);
  let hl = -1;
  const hide = () => { drop.classList.remove("show"); hl = -1; };
  const show = () => {
    const matches = searchAirports(input.value);
    if (!matches.length || input.value.trim().length === 0) { hide(); return; }
    if (matches.length === 1 && matches[0].code === input.value.trim().toUpperCase()) { hide(); return; }
    drop.innerHTML = matches.map((ap, i) => `
      <div class="ac-item" data-code="${esc(ap.code)}" data-i="${i}">
        <b>${esc(ap.code)}</b><span>${esc(ap.city)} · ${esc(ap.name)}</span><small>${esc(countryName(ap))}</small>
      </div>`).join("");
    drop.classList.add("show");
    drop.querySelectorAll(".ac-item").forEach(item => item.addEventListener("mousedown", e => {
      e.preventDefault();
      input.value = item.dataset.code;
      hide();
      updateCustomVisibility(side);
      updatePreview();
    }));
  };
  input.addEventListener("input", () => { show(); updateCustomVisibility(side); updatePreview(); });
  input.addEventListener("focus", show);
  input.addEventListener("blur", () => setTimeout(hide, 120));
  input.addEventListener("keydown", e => {
    const items = drop.querySelectorAll(".ac-item");
    if (!drop.classList.contains("show") || !items.length) return;
    if (e.key === "ArrowDown") { e.preventDefault(); hl = (hl + 1) % items.length; }
    else if (e.key === "ArrowUp") { e.preventDefault(); hl = (hl - 1 + items.length) % items.length; }
    else if (e.key === "Enter" && hl >= 0) {
      e.preventDefault();
      input.value = items[hl].dataset.code;
      hide(); updateCustomVisibility(side); updatePreview();
      return;
    } else if (e.key === "Escape") { hide(); return; }
    else return;
    items.forEach((it, i) => it.classList.toggle("hl", i === hl));
    items[hl].scrollIntoView({ block: "nearest" });
  });
}
setupAutocomplete("dep");
setupAutocomplete("arr");

function resolveAirportCode(side) {
  return $(`f-${side}`).value.trim().toUpperCase().split(/[\s·]/)[0];
}
const apPanelCode = { dep: null, arr: null };
const apNewCode = { dep: null, arr: null };
function updateCustomVisibility(side) {
  const code = resolveAirportCode(side);
  const known = getAirports()[code];
  const custom = state.customAirports[code];
  const panel = $(`custom-${side}`);
  if (custom) {
    apNewCode[side] = null;
    panel.hidden = false;
    $(`btn-update-${side}`).hidden = false;
    $(`tip-${side}`).textContent = tr("已收录的自定义机场 {0}，可修改后更新：", code);
    if (apPanelCode[side] !== code) {
      apPanelCode[side] = code;
      $(`f-${side}-name`).value = custom.name || "";
      $(`f-${side}-lat`).value = custom.lat;
      $(`f-${side}-lon`).value = custom.lon;
      $(`f-${side}-tz`).value = custom.tz;
    }
  } else {
    apPanelCode[side] = null;
    $(`btn-update-${side}`).hidden = true;
    panel.hidden = !(code.length >= 2 && !known);
    if (!panel.hidden) {
      if (apNewCode[side] !== code) {
        apNewCode[side] = code;
        for (const sfx of ["name", "lat", "lon", "tz"]) $(`f-${side}-${sfx}`).value = "";
        $(`tip-${side}`).textContent = tr("未收录的机场，请补充信息：");
      }
      if (/^[A-Z0-9]{3}$/.test(code)) fetchAirportInfo(code, side);
    } else {
      apNewCode[side] = null;
    }
  }
}
/* 未收录机场：飞常准 getAirportInfoByCode 自动预填名称与坐标（结果本地缓存，避免重复计费） */
const apInfoPending = new Set();
let apInfoCache = {};
try { apInfoCache = JSON.parse(localStorage.getItem("flightlog.apinfo.v1")) || {}; } catch (e) { apInfoCache = {}; }
function applyAirportInfo(code, side, bi) {
  if (resolveAirportCode(side) !== code || $(`custom-${side}`).hidden) return;
  if (!$(`f-${side}-lat`).value && isFinite(bi.lat)) $(`f-${side}-lat`).value = bi.lat;
  if (!$(`f-${side}-lon`).value && isFinite(bi.lon)) $(`f-${side}-lon`).value = bi.lon;
  if (!$(`f-${side}-tz`).value && isFinite(bi.offsetTime)) $(`f-${side}-tz`).value = bi.offsetTime / 3600;
  if (!$(`f-${side}-name`).value) $(`f-${side}-name`).value = bi.cname || bi.name || "";
  $(`tip-${side}`).textContent = tr("未收录的机场 {0}，已按飞常准预填（{1}），可修改后保存：", code, bi.cname || bi.name || code);
  updatePreview();
}
function fetchAirportInfo(code, side) {
  if (!settings.vfKey) return;
  const cached = apInfoCache[code];
  if (cached) { applyAirportInfo(code, side, cached); return; }
  if (apInfoPending.has(code)) return;
  apInfoPending.add(code);
  if (resolveAirportCode(side) === code) $(`tip-${side}`).textContent = tr("未收录的机场 {0}，正在通过飞常准获取坐标…", code);
  const req = NATIVE
    ? vfFetch({ airport: true, code, key: settings.vfKey }).catch(e => ({ ok: false, error: e.message }))
    : fetch("/api/airport-vf", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ key: settings.vfKey, code })
    }).then(r => r.json());
  req.then(r => {
    apInfoPending.delete(code);
    const bi = r.ok && r.payload && r.payload.item && r.payload.item.baseInfo;
    if (bi && isFinite(bi.lat) && isFinite(bi.lon)) {
      apInfoCache[code] = bi;
      try { localStorage.setItem("flightlog.apinfo.v1", JSON.stringify(apInfoCache)); } catch (e) { /* 缓存满时忽略 */ }
      applyAirportInfo(code, side, bi);
    } else if (resolveAirportCode(side) === code && !$(`custom-${side}`).hidden) {
      $(`tip-${side}`).textContent = tr("未收录的机场，请补充信息（飞常准：{0}）", r.error ? lookupError(r.error) : tr("无此机场坐标"));
    }
  }).catch(() => {
    apInfoPending.delete(code);
    if (resolveAirportCode(side) === code && !$(`custom-${side}`).hidden)
      $(`tip-${side}`).textContent = tr("未收录的机场，请补充信息（飞常准查询失败）");
  });
}
function customFromPanel(side, code, base) {
  const name = $(`f-${side}-name`).value.trim() || (base ? base.name : "");
  const city = $(`f-${side}-city`).value.trim() || (base ? base.city : "");
  const country = $(`f-${side}-country`).value.trim() || (base ? base.country : "");
  const lat = parseFloat($(`f-${side}-lat`).value);
  const lon = parseFloat($(`f-${side}-lon`).value);
  const tz = parseFloat($(`f-${side}-tz`).value);
  return {
    code, name, city: city, country: country,
    lat: isFinite(lat) ? lat : (base ? base.lat : NaN),
    lon: isFinite(lon) ? lon : (base ? base.lon : NaN),
    tz: isFinite(tz) ? tz : (base ? base.tz : 0),
    custom: true
  };
}
for (const side of ["dep", "arr"]) {
  $(`btn-update-${side}`).addEventListener("click", () => {
    const code = resolveAirportCode(side);
    const base = state.customAirports[code];
    if (!base) return;
    const ap = customFromPanel(side, code, base);
    if (!ap.name) { toast(tr("请填写机场名称"), "error"); $(`f-${side}-name`).focus(); return; }
    if (!isFinite(ap.lat) || !isFinite(ap.lon) || Math.abs(ap.lat) > 90 || Math.abs(ap.lon) > 180) {
      toast(tr("机场经纬度无效或超出范围"), "error"); return;
    }
    state.customAirports[code] = ap;
    saveState(state);
    renderAll();
    updatePreview();
    toast(tr("已更新机场 {0} · {1}", code, ap.name), "success");
  });
}
for (const side of ["dep", "arr"]) {
  for (const suffix of ["name", "lat", "lon", "tz", "city", "country"]) {
    $(`f-${side}-${suffix}`).addEventListener("input", updatePreview);
  }
}

function readAirportFromForm(side) {
  const code = resolveAirportCode(side);
  const aps = getAirports();
  const custom = state.customAirports[code];
  if (custom && !$(`custom-${side}`).hidden) return customFromPanel(side, code, custom);
  if (aps[code]) return aps[code];
  const name = $(`f-${side}-name`).value.trim();
  const city = $(`f-${side}-city`).value.trim();
  const lat = parseFloat($(`f-${side}-lat`).value);
  const lon = parseFloat($(`f-${side}-lon`).value);
  const tz = parseFloat($(`f-${side}-tz`).value);
  const country = $(`f-${side}-country`).value.trim();
  if (code.length >= 2 && name && isFinite(lat) && isFinite(lon)) {
    return { code, name, city: city, country: country, lat, lon, tz: isFinite(tz) ? tz : 0, custom: true };
  }
  return null;
}

function updatePreview() {
  const pv = $("form-preview");
  const dep = readAirportFromForm("dep"), arr = readAirportFromForm("arr");
  const date = $("f-date").value, dt = $("f-deptime").value, at = $("f-arrtime").value;
  if (!dep || !arr || dep.code === arr.code) { pv.classList.remove("show"); return; }
  const km = Math.round(haversineKm(dep, arr));
  let durText = tr("填写起降时间后计算时长");
  if (date && dt && at) {
    const min = flightDurationMin({ dep: dep.code, arr: arr.code, date, depTime: dt, arrTime: at }, { [dep.code]: dep, [arr.code]: arr });
    if (min) durText = `${tr("计划时长")} <b>${fmtDuration(min)}</b>`;
  }
  const dta = $("f-deptime-act").value, ata = $("f-arrtime-act").value;
  let actText = "";
  if (date && (dta || ata)) {
    const act = flightActuals({ dep: dep.code, arr: arr.code, date, depTime: dt, arrTime: at, depTimeAct: dta, arrTimeAct: ata }, { [dep.code]: dep, [arr.code]: arr });
    const parts = [];
    if (act.depDelayMin != null) parts.push(tr("起飞{0}", fmtDelay(act.depDelayMin)));
    if (act.arrDelayMin != null) parts.push(tr("到达{0}", fmtDelay(act.arrDelayMin)));
    if (act.actualDurationMin != null) parts.push(`${tr("实际时长")} <b>${fmtDuration(act.actualDurationMin)}</b>`);
    if (parts.length) actText = `<span class="pv-act ${delayClass(act.arrDelayMin != null ? act.arrDelayMin : act.depDelayMin)}">${parts.join(" · ")}</span>`;
  }
  pv.innerHTML = `<span class="pv-route">${esc(dep.code)} ⟶ ${esc(arr.code)}</span>
    <span>${esc(dep.city)} — ${esc(arr.city)}</span>
    <span>${tr("大圆距离")} <b>${fmtKm(km)} km</b></span><span>${durText}</span>${actText}`;
  pv.classList.add("show");
}
["f-date", "f-deptime", "f-arrtime", "f-deptime-act", "f-arrtime-act"].forEach(id => $(id).addEventListener("input", updatePreview));

/* 航班查询 */
function updateLookupSrc() {
  const date = $("lk-date").value;
  const old = date && lookupAgeDays(date) > VF_AGE_DAYS;
  $("lookup-src").textContent = settings.vfKey
    ? (old ? tr("飞常准 · 历史航班") : tr("飞常准 · 默认数据源"))
    : (old ? tr("需飞常准 Key · 一年前航班") : (settings.apiKey ? tr("AeroDataBox · 回退数据源") : tr("未配置 API · 手动录入")));
}
$("lk-date").addEventListener("input", updateLookupSrc);
$("btn-lookup").addEventListener("click", async () => {
  const num = $("lk-num").value.trim(), date = $("lk-date").value;
  const status = $("lookup-status");
  const title = document.querySelector(".lookup-title");
  if (!num || !date) {
    status.textContent = tr("请先输入航班号和日期。");
    status.className = "lookup-status show err";
    return;
  }
  $("btn-lookup").disabled = true;
  title.classList.add("loading");
  status.textContent = tr("正在查询航班信息…");
  status.className = "lookup-status show";
  try {
    const r = await lookupFlight(num, date, settings.apiKey, settings.vfKey);
    $("f-num").value = r.num;
    $("f-date").value = date;
    const alCode = (r.airline || "").toUpperCase();
    $("f-airline").value = getAirlines()[alCode] ? `${alCode} · ${getAirlines()[alCode].name}` : (r.airlineName || alCode);
    updateAirlinePanel();
    $("f-aircraft").value = r.aircraft || "";
    $("f-reg").value = r.reg || "";
    $("f-dep").value = r.dep || "";
    $("f-arr").value = r.arr || "";
    $("f-deptime").value = r.depTime || "";
    $("f-arrtime").value = r.arrTime || "";
    $("f-deptime-act").value = r.depTimeAct || "";
    $("f-arrtime-act").value = r.arrTimeAct || "";
    const aps = getAirports();
    for (const [side, code, name] of [["dep", r.dep, r.depName], ["arr", r.arr, r.arrName]]) {
      updateCustomVisibility(side);
      if (code && !aps[code] && name && !$(`f-${side}-name`).value) $(`f-${side}-name`).value = name;
    }
    updatePreview();
    const da = aps[r.dep], aa = aps[r.arr];
    const extra = [];
    if (r.depTimeAct || r.arrTimeAct) extra.push(tr("实际 {0} → {1}（已填入实际字段）", r.depTimeAct || "—", r.arrTimeAct || "—"));
    if (r.depTerminal || r.arrTerminal) extra.push(tr("航站楼 {0} → {1}", r.depTerminal || "—", r.arrTerminal || "—"));
    if (r.statusCN) extra.push(tr("状态 {0}", tr(r.statusCN)));
    const srcNote = tr("来自 {0}{1}{2}。", r.provider === "vf" ? tr("飞常准") : "AeroDataBox", r.fallback ? tr("（飞常准额度耗尽，自动回退）") : "", r.cached ? tr("（10 分钟内缓存，未消耗额度）") : "");
    status.innerHTML = `${tr("✓ 已找到")} <b>${esc(r.num)}</b>${tr("：{0} ⟶ {1} · {2} · 计划 {3}–{4}（当地时间）。{5}{6}{7}", esc(da ? da.city : r.dep), esc(aa ? aa.city : r.arr), esc(r.aircraft || tr("机型未知")), esc(r.depTime), esc(r.arrTime), extra.length ? "<br>" + extra.map(esc).join(" · ") + (isEnglish() ? ". " : "。") : "", srcNote, (!da || !aa) ? tr(" 该机场未收录，请补充坐标信息。") : "")}`;
    status.className = "lookup-status show ok";
    updateLookupSrc();
    renderUsageChip();
  } catch (err) {
    status.textContent = err.message || tr("查询失败，请手动录入。");
    status.className = "lookup-status show err";
  } finally {
    $("btn-lookup").disabled = false;
    title.classList.remove("loading");
  }
});
$("lk-num").addEventListener("keydown", e => { if (e.key === "Enter") { e.preventDefault(); $("btn-lookup").click(); } });

/* 保存 */
$("flight-form").addEventListener("submit", e => {
  e.preventDefault();
  const num = $("f-num").value.trim().toUpperCase().replace(/\s+/g, "");
  const date = $("f-date").value;
  const al = parseAirlineInput($("f-airline").value);
  if (!IATA_RE.test(al.code)) {
    updateAirlinePanel();
    toast(tr("请为「{0}」补充二字码并收录后再保存", al.name || $("f-airline").value), "error");
    $("f-al-code").focus();
    return;
  }
  const dep = readAirportFromForm("dep"), arr = readAirportFromForm("arr");
  const depTime = $("f-deptime").value, arrTime = $("f-arrtime").value;
  if (!num || !date || !al.code || !depTime || !arrTime) { toast(tr("请填写所有必填项（*）"), "error"); return; }
  if (!dep) { toast(tr("出发机场未收录，请补充名称与经纬度"), "error"); return; }
  if (!arr) { toast(tr("到达机场未收录，请补充名称与经纬度"), "error"); return; }
  if (dep.code === arr.code) { toast(tr("出发与到达机场不能相同"), "error"); return; }
  if (Math.abs(dep.lat) > 90 || Math.abs(arr.lat) > 90 || Math.abs(dep.lon) > 180 || Math.abs(arr.lon) > 180) {
    toast(tr("机场经纬度超出范围"), "error"); return;
  }
  if (dep.custom) state.customAirports[dep.code] = dep;
  if (arr.custom) state.customAirports[arr.code] = arr;

  const data = {
    num, date, airline: al.code, airlineName: state.customAirlines[al.code]?.name ?? AIRLINES[al.code]?.name ?? al.name,
    aircraft: $("f-aircraft").value.trim(),
    reg: $("f-reg").value.trim().toUpperCase(),
    dep: dep.code, arr: arr.code, depTime, arrTime,
    depTimeAct: $("f-deptime-act").value, arrTimeAct: $("f-arrtime-act").value,
    cabin: $("f-cabin").value,
    seat: $("f-seat").value.trim().toUpperCase(),
    note: $("f-note").value.trim()
  };
  let saved;
  if (editingId) {
    const idx = state.flights.findIndex(f => f.id === editingId);
    if (idx < 0) { toast(tr("未找到要编辑的航段"), "error"); return; }
    saved = enrich({ ...state.flights[idx], ...data });
    state.flights[idx] = saved;
  } else {
    saved = enrich({ id: `f${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`, ...data });
    state.flights.push(saved);
  }
  saved.updatedAt = new Date().toISOString();
  saveState(state);
  closeModal("flight-modal");
  renderAll();
  toast(`${editingId ? tr("已更新") : tr("已记录")} ${saved.num} · ${saved.dep}→${saved.arr} · ${fmtDuration(saved.durationMin)}`, "success");
  if (currentView === "map") {
    const aps = getAirports();
    focusFlightOnMap(aps[saved.dep], aps[saved.arr]);
  }
  editingId = null;
});

/* ============ 设置与数据 ============ */
function renderUsageChip() {
  const u = lookupUsage();
  const chip = $("usage-chip");
  if (u.quota && Date.now() - u.quota.ts < 3600000) {
    chip.textContent = tr("官方额度剩余 {0} / {1}", u.quota.remaining, u.quota.limit);
    chip.classList.toggle("warn", u.quota.remaining <= 100);
  } else {
    chip.textContent = tr("本月已用 {0} 次 · 免费额度 600", u.count);
    chip.classList.toggle("warn", u.count >= 500);
  }
  $("vf-usage-chip").textContent = tr("本月已用 {0} 次 · 飞常准", u.vf || 0);
}
$("btn-settings").addEventListener("click", () => {
  $("set-apikey").value = settings.apiKey || "";
  $("set-vfkey").value = settings.vfKey || "";
  $("set-count").textContent = state.flights.length;
  renderKeyStatus();
  openModalMotion($("settings-modal"));
});
function renderKeyStatus() {
  $("key-status").className = "set-note";
  $("key-status").textContent = settings.apiKey ? tr("已配置 Key：作为飞常准额度耗尽时的回退源（近一年）。") : tr("尚未配置 Key：飞常准额度耗尽时将无法自动回退。");
  $("key-status").classList.add("show");
  $("vfkey-status").className = "set-note show";
  $("vfkey-status").textContent = settings.vfKey ? tr("已配置 Key：飞常准为默认查询源（全部日期），额度耗尽时自动回退 AeroDataBox。") : tr("尚未配置 Key：默认源不可用；一年内航班将直接使用 AeroDataBox（若已配置），一年前航班无法在线查询。");
  renderUsageChip();
}
$("btn-save-key").addEventListener("click", () => {
  settings.apiKey = $("set-apikey").value.trim();
  saveSettings(settings);
  const note = $("key-status");
  note.textContent = settings.apiKey ? tr("✓ 已保存。飞常准额度耗尽时，近一年内的查询自动回退 AeroDataBox。") : tr("✓ 已清除 Key。回退源已停用。");
  note.className = "set-note show ok";
  updateLookupSrc();
  renderUsageChip();
});
$("btn-test-key").addEventListener("click", async () => {
  const key = $("set-apikey").value.trim();
  const note = $("key-status");
  const btn = $("btn-test-key");
  btn.disabled = true;
  note.className = "set-note show";
  note.textContent = tr("正在连接 AeroDataBox…");
  try {
    const r = await testApiKey(key);
    note.className = "set-note show ok";
    note.textContent = tr("✓ 连接成功：{0}。Key 与免费订阅有效，可以开始查询航班。", r.name);
    if (key !== settings.apiKey) { settings.apiKey = key; saveSettings(settings); updateLookupSrc(); }
  } catch (err) {
    note.className = "set-note show err";
    note.textContent = "✕ " + (err.message || tr("连接失败"));
  } finally {
    btn.disabled = false;
    renderUsageChip();
  }
});
$("btn-save-vfkey").addEventListener("click", () => {
  settings.vfKey = $("set-vfkey").value.trim();
  saveSettings(settings);
  const note = $("vfkey-status");
  note.textContent = settings.vfKey ? tr("✓ 已保存。飞常准为默认查询源（全部日期），额度耗尽时回退 AeroDataBox。") : tr("✓ 已清除 Key。默认源已停用，一年内航班改用 AeroDataBox（若已配置）。");
  note.className = "set-note show ok";
  updateLookupSrc();
});
$("btn-test-vfkey").addEventListener("click", async () => {
  const key = $("set-vfkey").value.trim();
  const note = $("vfkey-status");
  const btn = $("btn-test-vfkey");
  btn.disabled = true;
  note.className = "set-note show";
  note.textContent = tr("正在连接飞常准 MCP…");
  try {
    const r = await testVfKey(key);
    note.className = "set-note show ok";
    note.textContent = tr("✓ 连接成功：发现 {0} 个工具，Key 有效（连接测试不消耗积分）。", r.tools.length);
    if (key !== settings.vfKey) { settings.vfKey = key; saveSettings(settings); updateLookupSrc(); }
  } catch (err) {
    note.className = "set-note show err";
    note.textContent = "✕ " + (err.message || tr("连接失败"));
  } finally {
    btn.disabled = false;
  }
});
/* ---- GitHub 跨设备同步 ---- */
function fillGhFields() {
  $("gh-token").value = gh.token || "";
  $("gh-repo").value = gh.repo || "";
  $("gh-enabled").checked = !!gh.enabled;
  updateSyncUI();
}
$("btn-settings").addEventListener("click", fillGhFields);
$("gh-enabled").addEventListener("change", async e => {
  gh.enabled = e.target.checked;
  await ghSaveCfg();
  updateSyncUI();
  if (gh.enabled) syncNow("enable");
});
$("btn-gh-connect").addEventListener("click", async () => {
  const note = $("gh-status");
  const btn = $("btn-gh-connect");
  btn.disabled = true;
  note.className = "set-note show";
  note.textContent = tr("正在连接 GitHub…");
  try {
    const r = await ghConnect($("gh-token").value);
    $("gh-repo").value = gh.repo;
    if (!gh.enabled) { gh.enabled = true; $("gh-enabled").checked = true; await ghSaveCfg(); }
    note.className = "set-note show ok";
    note.textContent = r.repoMissing
      ? tr("✓ 已连接 {0}。仓库尚不存在：点「创建私有仓库」建立 {1}。", r.login, gh.repo)
      : tr("✓ 已连接 {0} · {1}", r.login, gh.repo);
    if (!r.repoMissing) syncNow("connect");
  } catch (err) {
    note.className = "set-note show err";
    note.textContent = "✕ " + (err.message || tr("连接失败"));
  } finally {
    btn.disabled = false;
    updateSyncUI();
  }
});
$("btn-gh-create").addEventListener("click", async () => {
  const btn = $("btn-gh-create");
  btn.disabled = true;
  try {
    await ghCreateRepo();
    toast(tr("已创建私有仓库 {0} 并完成首次同步", gh.repo), "success");
  } catch (err) {
    toast(err.message || tr("创建仓库失败"), "error");
  } finally {
    btn.disabled = false;
    updateSyncUI();
  }
});
$("btn-gh-sync").addEventListener("click", () => syncNow("manual"));
$("gh-repo").addEventListener("change", async e => {
  const v = e.target.value.trim();
  if (!/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(v)) {
    toast(tr("仓库格式应为 owner/repo"), "error");
    e.target.value = gh.repo;
    return;
  }
  gh.repo = v;
  ghStatus.repoMissing = false;
  await ghSaveCfg();
  updateSyncUI();
});
$("btn-export").addEventListener("click", async () => {
  const blob = new Blob([JSON.stringify({ app: "FlightLog", version: 1, exportedAt: new Date().toISOString(), flights: state.flights, customAirports: state.customAirports, customAirlines: state.customAirlines, airlineColors: state.airlineColors, airlineColors2: state.airlineColors2, deleted: state.deleted || {}, fieldTs: state.fieldTs || {} }, null, 2)], { type: "application/json" });
  const name = `flightlog-${new Date().toISOString().slice(0, 10)}.json`;
  if (NATIVE?.exportJson) {
    try {
      if (await NATIVE.exportJson(name, textToB64(await blob.text()))) toast(tr("已导出 JSON 备份"), "success");
    } catch (error) { toast(String(error), "error"); }
    return;
  }
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 3000);
  toast(tr("已导出 JSON 备份"), "success");
});
$("btn-import").addEventListener("click", () => $("import-file").click());
$("import-file").addEventListener("change", async e => {
  const file = e.target.files[0];
  e.target.value = "";
  if (!file) return;
  try {
    const data = JSON.parse(await file.text());
    const flights = Array.isArray(data) ? data : data.flights;
    if (!Array.isArray(flights)) throw new Error(tr("格式不正确"));
    const valid = flights.filter(f => f && f.num && f.date && f.dep && f.arr);
    if (!valid.length) throw new Error(tr("文件中没有有效航段"));
    if (!confirm(tr("导入将替换当前的 {0} 段记录为文件中的 {1} 段，确定继续？", state.flights.length, valid.length))) return;
    const now = new Date().toISOString();
    state.flights = valid.map((f, i) => enrich({ id: f.id || `imp${Date.now().toString(36)}${i}`, ...f, updatedAt: now }));
    if (data.customAirports && typeof data.customAirports === "object") state.customAirports = data.customAirports;
    if (data.customAirlines && typeof data.customAirlines === "object") state.customAirlines = data.customAirlines;
    if (data.airlineColors && typeof data.airlineColors === "object") state.airlineColors = data.airlineColors;
    if (data.airlineColors2 && typeof data.airlineColors2 === "object") state.airlineColors2 = data.airlineColors2;
    state.deleted = (data.deleted && typeof data.deleted === "object") ? data.deleted : {};
    saveState(state);
    closeModal("settings-modal");
    renderAll();
    toast(tr("已导入 {0} 段航程", valid.length), "success");
  } catch (err) {
    toast(tr("导入失败：{0}", err.message), "error");
  }
});
$("btn-clear").addEventListener("click", () => {
  if (!confirm(tr("确定清空全部 {0} 段飞行记录？此操作不可撤销（建议先导出备份）。", state.flights.length))) return;
  const clearTs = new Date().toISOString();
  state.deleted = state.deleted || {};
  for (const f of state.flights) state.deleted[f.id] = clearTs;
  state.flights = [];
  state.customAirports = {};
  state.customAirlines = {};
  state.airlineColors = {};
  state.airlineColors2 = {};
  saveState(state);
  closeModal("settings-modal");
  renderAll();
  toast(tr("已清空全部记录"), "info");
});

/* ============ 全局 ============ */
document.addEventListener("keydown", e => {
  if (e.key === "Escape") {
    if ($("flight-modal").classList.contains("show")) closeModal("flight-modal");
    else if ($("settings-modal").classList.contains("show")) closeModal("settings-modal");
    else if (drawerList && drawerFlightId) renderMapDrawer();
    else if (drawerEl.classList.contains("show")) closeDrawer();
  }
});

function renderAll() {
  window.flightPanel?.update();
  syncAirlineVars();
  renderMapRoutes();
  renderHUD();
  renderLegend();
  renderLog();
  renderStatsView();
  renderAirlineList();
  // A sync may replace or delete records while the drawer is open.
  if (drawerList) {
    const current = state.flights.find(f => f.id === drawerFlightId);
    if (current && matchesMapDrawer(current, drawerList)) openDrawer(current.id);
    else {
      const list = drawerContent.querySelector(".route-list");
      if (list) drawerList.scrollTop = list.scrollTop;
      renderMapDrawer();
    }
  }
  $("set-count").textContent = state.flights.length;
}

/* ============ 1:1 手势：抽屉横滑 / 移动 sheet 下滑（速度投影 + 橡胶带 + 可中断） ============ */
function initGestures() {
  Motion.set(drawerEl, "x", drawerClosed(), writeDrawer);
  moveNavInd(true);
  moveBaseInd(true);
  const ignoreInteractive = e => !!e.target.closest("button, input, select, textarea, a, summary, .al-swatch");
  Motion.attachDrag(drawerEl, {
    axis: "x", sign: 1, dim: drawerWidth(),
    isActive: () => currentView !== "map" && drawerEl.classList.contains("show"),
    ignore: ignoreInteractive,
    value: () => Motion.value(drawerEl, "x"),
    onGrab: () => Motion.stop(drawerEl, "x"),
    onChange: px => Motion.set(drawerEl, "x", px, writeDrawer),
    onRelease: (px, vel, moved) => {
      const applyX = writeDrawer;
      if (!moved) { Motion.animate(drawerEl, "x", 0, { damping: 1, response: .3, rest: .5, restV: 5, apply: applyX }); return; }
      const w = drawerWidth();
      /* 投影落点决定提交/回弹：小甩动也能"扔"出去 */
      const commit = px + Motion.project(vel) > w * .33 || vel > 700;
      if (commit) closeDrawer({ velocity: vel, damping: .8 });
      else Motion.animate(drawerEl, "x", 0, { velocity: vel, damping: Math.abs(vel) > 250 ? .8 : 1, response: .3, rest: .5, restV: 5, apply: applyX });
    }
  });
  for (const id of ["flight-modal", "settings-modal"]) {
    const wrap = $(id), modal = wrap.querySelector(".modal"), head = wrap.querySelector(".modal-head");
    const applyY = v => { modal.style.transform = `translateY(${v}px)`; };
    Motion.attachDrag(head, {
      axis: "y", sign: 1, dim: wrap.clientHeight || innerHeight,
      isActive: () => wrap.classList.contains("show") && isSheet(),
      ignore: e => !!e.target.closest("button"),
      value: () => Motion.value(modal, "y"),
      onGrab: () => Motion.stop(modal, "y"),
      onChange: px => Motion.set(modal, "y", px, applyY),
      onRelease: (px, vel, moved) => {
        if (!moved) { Motion.animate(modal, "y", 0, { damping: 1, response: .3, rest: .5, restV: 5, apply: applyY }); return; }
        const dim = wrap.clientHeight;
        const commit = px + Motion.project(vel) > dim * .3 || vel > 600;
        if (commit) closeModal(id, { velocity: vel, damping: .8 });
        else Motion.animate(modal, "y", 0, { velocity: vel, damping: Math.abs(vel) > 250 ? .8 : 1, response: .3, rest: .5, restV: 5, apply: applyY });
      }
    });
  }
  addEventListener("resize", () => {
    drawerW = 0;
    if (!drawerEl.classList.contains("show")) Motion.set(drawerEl, "x", drawerClosed(), writeDrawer);
    else writeDrawer(Motion.value(drawerEl, "x"));
    moveNavInd(true);
    moveBaseInd(true);
  });
}

/* 启动 */
function renderPanDirBtn() {
  const b = $("btn-pan-dir");
  const follow = settings.panDir !== "scroll";
  b.textContent = follow ? tr("跟手") : tr("滚动");
  b.title = follow
    ? tr("当前：画面跟随手指方向移动。点击切换为文档滚动方向")
    : tr("当前：画面按文档滚动方向移动。点击切换为跟随手指方向");
  b.classList.toggle("alt", !follow);
}
$("btn-pan-dir").addEventListener("click", () => {
  settings.panDir = settings.panDir === "scroll" ? "follow" : "scroll";
  saveSettings(settings);
  renderPanDirBtn();
  toast(settings.panDir === "scroll" ? tr("双指平移：滚动方向") : tr("双指平移：跟手方向"), "info");
});
function renderZoomLabels() {
  for (const [direction, key] of [["in", "放大"], ["out", "缩小"]]) {
    const button = document.querySelector(".leaflet-control-zoom-" + direction);
    if (button) {
      button.title = tr(key);
      button.setAttribute("aria-label", tr(key));
    }
  }
}

function renderGestureHint() {
  $("map-gesture-text").textContent = currentBasemap === DEFAULT_BASEMAP
    ? tr("拖动旋转 · 捏合 / 滚轮缩放")
    : tr("双指平移 · 捏合缩放　|　滚轮缩放");
}

function changeLanguage(choice) {
  const airline = state.flights.find(f => airlineInfo(f.airline, f.airlineName).name === logFilters.airline);
  applyLanguage(choice);
  if (airline) logFilters.airline = airlineInfo(airline.airline, airline.airlineName).name;
  $("map-hud").querySelectorAll(".hud-lab").forEach((label, i) => { label.textContent = tr(hudLabels[i]); });
  offlineGlobe?.hideTip();
  renderGestureHint();
  renderZoomLabels();
  renderPanDirBtn();
  renderAll();
  renderKeyStatus();
  updateDiskStatus();
  updateSyncUI();
  moveNavInd(true);
  moveBaseInd(true);
}
languagePicker.addEventListener("change", event => {
  const choice = event.target.value;
  changeLanguage(choice);
  try { localStorage.setItem(languageKey, choice); }
  catch { toast(tr("语言已切换，但未能保存到本机"), "info"); }
});
window.addEventListener("languagechange", () => {
  if (languagePicker.querySelector(":checked").value === "auto") changeLanguage("auto");
});
window.addEventListener("storage", event => {
  if (event.key === languageKey) changeLanguage(event.newValue);
});

renderPanDirBtn();
initGestures();
ensureMap();
renderLog();
renderStatsView();
initDiskSync().then(() => { snapshotFields(state); ghInit(); });
