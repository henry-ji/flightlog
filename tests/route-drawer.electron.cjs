// Run with node_modules/.bin/electron tests/route-drawer.electron.cjs
const { app, BrowserWindow, ipcMain, session } = require("electron");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const root = path.resolve(__dirname, "..");
const trip = { dep: "PEK", arr: "SHA", depTime: "09:15", arrTime: "11:30", airline: "CA", aircraft: "A320", reg: "B-1234" };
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
  const mapStyles = async () => {
    await new Promise(resolve => setTimeout(resolve, 500));
    return [".brand", ".nav-btn.active", ".top-actions .btn-icon", "#btn-add",
    ".hud-num", ".hud-lab", ".map-gesture-hint", ".basemap-switch button.active", ".map-fit",
    ".legend-chip", ".legend-chip small", ".map-legend"].map(selector => {
      const style = getComputedStyle(document.querySelector(selector));
      return [selector, style.color, style.textShadow, style.background, style.boxShadow];
    });
  };
  const camera = offlineGlobe.getCamera();
  const surface = offlineGlobe.surface;
  let globeStyles;
  const sample = document.createElement("canvas").getContext("2d");
  restoreAppearance("dark");
  for (const mode of ["light", "dark"]) {
    restoreAppearance(mode);
    // Read the rendered surface synchronously before the WebGL backbuffer clears.
    sample.drawImage(surface.softwareCanvas || surface.canvas, 0, 0);
    const green = sample.getImageData(0, 0, 1, 1).data[1];
    if ((green > 140) !== (mode === "light") ||
        document.documentElement.hasAttribute("data-light-map") !== (mode === "light") ||
        JSON.stringify(camera) !== JSON.stringify(offlineGlobe.getCamera())) throw Error(`Globe appearance ${mode}, green channel ${green}`);
    if (mode === "light") globeStyles = await mapStyles();
  }
  logFilters.q = $("log-search").value = "unrelated";
  const pin = offlineGlobe.visibleAirports.find(p => p.item.code === "PEK");
  offlineGlobe.options.select(pin);
  const snapshot = JSON.stringify(state);
  // A preference update in another tab keeps the drawer open. Clicking outside closes it.
  const pick = newValue => window.dispatchEvent(new StorageEvent("storage", {key: languageKey, newValue}));
  $("set-apikey").value = "draft";
  logFilters.airline = "中国国际航空";
  pick("en");
  if (logFilters.airline !== "Air China" || !$("drawer-content").textContent.includes("Departures: 2") ||
      !$("drawer-content").textContent.includes("Air China")) throw Error("English map drawer");
  pick("zh-Hans");
  if (logFilters.airline !== "中国国际航空" || $("set-apikey").value !== "draft" ||
      JSON.stringify(state) !== snapshot) throw Error("Language switch changed user data");
  logFilters.airline = $("set-apikey").value = "";
  const ticket = document.querySelector(".route-ticket");
  if (!ticket.querySelector(".rt-foot").textContent.includes("B-1234 · A320") ||
      !ticket.querySelector(".rt-arc").textContent.includes("2h15m · ") ||
      !ticket.querySelector(".rt-arc").textContent.includes(" km")) throw Error("Ticket fields");
  const airport = [currentView, ids(), document.querySelector(".drawer-summary").textContent];
  document.querySelector(".route-ticket").click();
  await waitFor(() => document.querySelector(".drawer-fields[data-lg-refraction]"));
  const firstField = () => document.querySelector(".drawer-fields .df").textContent;
  if (firstField() !== "机号B-1234") throw Error("Map field order");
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
  if (firstField() !== "机型A320") throw Error("Log field order");
  const logStyle = detailStyle();
  const log = [currentView, drawerFlightId, !!$("drawer-back")];
  await close();
  switchView("map");
  setBasemap("streets");
  return { globeStyles, streetStyles: await mapStyles(), airport, airportBack, offline, detail, restored, online, filteredAirport, afterSync, mapStyle, logStyle, log };
}

app.whenReady().then(async () => {
  session.defaultSession.webRequest.onBeforeRequest({ urls: ["http://*/*", "https://*/*"] },
    (_, done) => done({ cancel: true }));
  const win = new BrowserWindow({ show: false, width: 1280, height: 800, webPreferences: {
    additionalArguments: ["--flightlog-language=fr-FR"],
    preload: path.join(root, "electron/preload.js"), sandbox: true, contextIsolation: true, backgroundThrottling: false
  } });
  await win.loadFile(path.join(root, "index.html"));
  const run = code => win.webContents.executeJavaScript(code);
  const selectLanguage = choice => run(`document.querySelector('input[name="language"][value="${choice}"]').click()`);
  const currentLanguage = () => run('[document.documentElement.lang, languagePicker.querySelector(":checked").value]');
  assert.deepEqual(await currentLanguage(), ["en", "auto"]);
  assert.equal(await run('resolveLanguage("auto", "zh-CN")'), "zh-Hans");
  assert.equal(await run('resolveLanguage("auto", "en-GB")'), "en");
  assert.equal(await run('getAirports().PEK.city'), "Beijing Capital");
  assert.equal(await run('airlineInfo("CA").name'), "Air China");
  assert.equal(await run('$("f-cabin").options[0].text'), "Economy");
  assert.equal(await run('$("f-cabin").options[0].value'), "经济舱");
  assert.equal(await run('document.querySelector(".hud-lab").textContent'), "Flights");
  await selectLanguage("zh-Hans");
  assert.deepEqual(await currentLanguage(), ["zh-Hans", "zh-Hans"]);
  assert.equal(await run('document.querySelector(".hud-lab").textContent'), "段航程");
  await win.loadFile(path.join(root, "index.html"));
  assert.deepEqual(await currentLanguage(), ["zh-Hans", "zh-Hans"]);
  await selectLanguage("auto");
  assert.deepEqual(await currentLanguage(), ["en", "auto"]);
  await selectLanguage("zh-Hans");
  const result = await win.webContents.executeJavaScript("(" + exercise.toString() + ")()");
  assert.deepEqual(result.globeStyles, result.streetStyles);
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
  for (const base of ["globe", "dark"]) {
    await run(`switchView("map"); setBasemap("${base}"); openMapDrawer("PEK");`);
    const position = base === "globe" ? "offlineGlobe.getCamera()" : "map.getCenter()";
    const point = { x: 280, y: 360 };
    const send = (type, x = point.x) => win.webContents.sendInputEvent({
      ...point, x, type, button: "left", clickCount: 1, modifiers: type === "mouseMove" ? ["leftButtonDown"] : []
    });
    const settle = () => new Promise(resolve => setTimeout(resolve, 180));
    await settle();
    await run('new Promise(resolve => { const check = () => Motion.value(drawerEl, "x") === 0 ? resolve() : requestAnimationFrame(check); check(); })');
    const left = await run('drawerEl.getBoundingClientRect().left');
    point.x = Math.round(left + 120);
    point.y = 60;
    send("mouseDown");
    for (const dx of [-60, 180]) {
      send("mouseMove", point.x + dx);
      assert.equal(await run("drawerEl.getBoundingClientRect().left"), left);
    }
    send("mouseUp", point.x + 180);
    assert.ok(await run("!!drawerList"));
    point.x = 280;
    point.y = 360;
    const initial = await run(position);
    await run('document.elementFromPoint(280,360).dispatchEvent(new WheelEvent("wheel", {deltaX: 18, bubbles:true}))');
    await settle();
    const moved = await run(position);
    assert.notDeepEqual(moved, initial);
    send("mouseDown");
    send("mouseMove", 310);
    send("mouseMove", 350);
    await settle();
    send("mouseUp", 350);
    await settle();
    assert.notDeepEqual(await run(position), moved);
    assert.ok(await run("!!drawerList"));
    send("mouseDown");
    send("mouseUp");
    await settle();
    assert.equal(await run("drawerList"), null);
  }
  console.log("Airport, route and log drawer navigation, filtering, sync and glass passed");
  app.exit(0);
}).catch(err => { console.error(err); app.exit(1); });
