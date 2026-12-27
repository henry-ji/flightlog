// Run with node_modules/.bin/electron tests/route-drawer.electron.cjs
const { app, BrowserWindow, ipcMain, session } = require("electron");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const root = path.resolve(__dirname, "..");
const trip = { dep: "PEK", arr: "SHA", depTime: "09:15", arrTime: "11:30", airline: "CA" };
const flights = [
  { ...trip, id: "out", num: "CA1501", date: "2026-02-10" },
  { ...trip, id: "back", num: "MU5110", airline: "MU", date: "2026-03-08", dep: "SHA", arr: "PEK" },
  { ...trip, id: "other", num: "CA1315", date: "2026-04-01", arr: "CAN" },
  { ...trip, id: "unrelated", num: "CA1837", date: "2026-05-02", dep: "CAN", note: "PEK" }
];

// Use the real preload with a disposable profile and read-only, offline fixtures.
app.setPath("userData", fs.mkdtempSync(path.join(os.tmpdir(), "flightlog-drawer-")));
ipcMain.handle("fl:read", (_, channel) => ({ text: JSON.stringify(channel === "data" ? { flights } : {}) }));
ipcMain.handle("fl:offline-land-mask", () =>
  "data:image/png;base64," + fs.readFileSync(path.join(root, "ios/FlightLog/LandMask.png")).toString("base64"));

async function exercise() {
  const waitFor = async fn => {
    for (let i = 0; i < 150; i++) {
      if (fn()) return;
      await new Promise(resolve => setTimeout(resolve, 60));
    }
    throw Error("Timed out waiting for " + fn);
  };
  const ids = () => Array.from(document.querySelectorAll(".route-ticket"), el => el.dataset.id);
  const close = async () => {
    $("drawer-close").click();
    await waitFor(() => !$("drawer").classList.contains("show"));
  };
  const detailStyle = () => [".drawer-heading", ".drawer-card", ".d-chip", ".drawer-fields", "#drawer-map"].map(selector => {
    const style = getComputedStyle(document.querySelector(selector));
    return [style.borderRadius, style.padding, style.background, style.color];
  });
  await waitFor(() => offlineGlobe?.visibleRoutes.length === 3);
  logFilters.q = $("log-search").value = "unrelated";
  const pin = offlineGlobe.visibleAirports.find(p => p.item.code === "PEK");
  offlineGlobe.options.select(pin);
  const airport = [currentView, ids(), document.querySelector(".drawer-summary").textContent];
  document.querySelector(".route-ticket").click();
  await waitFor(() => document.querySelector(".drawer-fields[data-lg-refraction]"));
  const mapStyle = detailStyle();
  document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
  const airportBack = [ids(), document.activeElement.dataset.id];
  await close();

  const route = offlineGlobe.visibleRoutes.find(r => r.item.flights.length === 2);
  offlineGlobe.options.select(route);
  await waitFor(() => document.querySelector(".route-ticket[data-lg-refraction]"));
  const offline = [currentView, ids(), $("drawer").dataset.lgRefraction];
  document.querySelector(".route-ticket").click();
  const detail = drawerFlightId;
  $("drawer-back").click();
  const restored = ids();
  await close();

  document.querySelector('.legend-chip[data-al="MU"]').click();
  setBasemap("dark");
  const hit = routeLayer.getLayers().find(layer =>
    layer.options.className === "route-hit" && layer.getTooltip().getContent().includes("CA1501"));
  hit.fire("click");
  const online = [currentView, ids(), logFilters.q, $("log-search").value];
  document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
  await waitFor(() => !$("drawer").classList.contains("show"));
  const marker = airportLayer.getLayers().find(layer => layer.getTooltip().getContent().includes("PEK"));
  marker.fire("click");
  const filteredAirport = [currentView, ids(), logFilters.q, $("log-search").value];
  document.querySelector(".route-ticket").click();
  state.flights = state.flights.filter(f => f.id !== "other");
  renderAll();
  const afterSync = ids();
  await close();
  logFilters.q = $("log-search").value = "";
  restoreAppearance("dark");
  switchView("log");
  document.querySelector('.flight-row[data-id="out"]').click();
  await waitFor(() => document.querySelector(".drawer-fields[data-lg-refraction]"));
  const logStyle = detailStyle();
  const log = [currentView, drawerFlightId, !!$("drawer-back")];
  await close();
  return { airport, airportBack, offline, detail, restored, online, filteredAirport, afterSync, mapStyle, logStyle, log };
}

app.whenReady().then(async () => {
  session.defaultSession.webRequest.onBeforeRequest({ urls: ["http://*/*", "https://*/*"] },
    (_, done) => done({ cancel: true }));
  const win = new BrowserWindow({ show: false, width: 1280, height: 800, webPreferences: {
    preload: path.join(root, "electron/preload.js"), sandbox: true, contextIsolation: true, backgroundThrottling: false
  } });
  await win.loadFile(path.join(root, "index.html"));
  const result = await win.webContents.executeJavaScript("(" + exercise.toString() + ")()");
  assert.deepEqual(result.airport, ["map", ["other", "back", "out"], "3 段航班 · 出发 2 段 · 到达 1 段"]);
  assert.deepEqual(result.airportBack, [["other", "back", "out"], "other"]);
  assert.deepEqual(result.offline.slice(0, 2), ["map", ["back", "out"]]);
  assert.match(result.offline[2], /^(svg|canvas)$/);
  assert.equal(result.detail, "back");
  assert.deepEqual(result.restored, ["back", "out"]);
  assert.deepEqual(result.online, ["map", ["out"], "unrelated", "unrelated"]);
  assert.deepEqual(result.filteredAirport, ["map", ["other", "out"], "unrelated", "unrelated"]);
  assert.deepEqual(result.afterSync, ["out"]);
  assert.deepEqual(result.log, ["log", "out", false]);
  assert.deepEqual(result.logStyle, result.mapStyle);
  console.log("Airport, route and log drawer navigation, filtering, sync and glass passed");
  app.exit(0);
}).catch(err => { console.error(err); app.exit(1); });
