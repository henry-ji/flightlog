"use strict";
(() => {
  const host = $("view-map");
  host.insertAdjacentHTML("beforeend", `
    <aside id="win-panel" class="lg lg--thick">
      <button id="win-grip" aria-expanded="true" aria-controls="win-body"></button>
      <div class="win-controls">
        <label class="lg lg--thin"><input type="search" id="win-search" autocomplete="off"></label>
        <button class="lg lg--thin" id="win-play">↻</button>
      </div>
      <div id="win-body">
        <div class="win-controls">
          <select id="win-airline" class="lg lg--thin"></select>
          <select id="win-year" class="lg lg--thin"></select>
        </div>
        <div class="win-controls win-summary">
          <strong id="win-count"></strong>
          <button class="lg lg--thin" id="win-clear" hidden>×</button>
          <select id="win-sort" class="lg lg--thin"></select>
        </div>
        <div id="win-tickets"></div>
      </div>
    </aside>
    <div id="win-light" hidden></div>`);
  const panel = $("win-panel"), grip = $("win-grip"), search = $("win-search");
  const cards = $("win-tickets"), airline = $("win-airline"), year = $("win-year");
  const light = $("win-light"), play = $("win-play");
  const reduced = matchMedia("(prefers-reduced-motion: reduce)");
  const sort = $("win-sort"), clearButton = $("win-clear");
  let selection = null, rows = [], frame = 0, startY, dragged = false;
  function collapse(value) {
    panel.classList.toggle("compact", value);
    $("win-body").inert = value;
    grip.setAttribute("aria-expanded", String(!value));
    grip.title = value ? (isEnglish() ? "Expand flights" : "展开航班列表")
      : (isEnglish() ? "Collapse flights" : "收起航班列表");
    grip.setAttribute("aria-label", grip.title);
  }
  grip.onpointerdown = e => {
    if (e.button !== 0) return;
    startY = e.clientY;
    dragged = false;
    grip.setPointerCapture(e.pointerId);
  };
  grip.onpointerup = e => {
    if (startY == null) return;
    const delta = e.clientY - startY;
    startY = null;
    dragged = Math.abs(delta) > 6;
    if (dragged) collapse(delta > 0);
  };
  grip.onpointercancel = () => { startY = null; };
  grip.onclick = e => { if (!dragged || !e.detail) collapse(!panel.classList.contains("compact")); };
  search.onfocus = search.onclick = () => collapse(false);

  function stop() {
    cancelAnimationFrame(frame);
    frame = 0;
    light.hidden = true;
    play.setAttribute("aria-pressed", "false");
  }
  function replay(list) {
    stop();
    const aps = getAirports();
    const queue = list.filter(f => aps[f.dep] && aps[f.arr] && f.dep !== f.arr).sort(newestFlightFirst).reverse();
    if (reduced.matches || !queue.length) return;
    play.setAttribute("aria-pressed", "true");
    const start = performance.now();
    let last, points, zoom;
    function tick(now) {
      const t = Math.max(0, (now - start) / 1650);
      const f = queue[Math.floor(t)];
      if (!f || currentView !== "map" || reduced.matches) return stop();
      const z = offlineGlobe ? null : map?.getZoom();
      if (last !== f || zoom !== z) {
        last = f;
        zoom = z;
        const a = aps[f.dep], b = aps[f.arr];
        points = offlineGlobe ? greatCirclePoints(a,b) : routeArcPoints(a,b);
        light.style.color = airlineInfo(f.airline, f.airlineName).color;
      }
      const u = t % 1, i = u * (points.length - 1), k = Math.floor(i);
      const p = L.latLng(points[k]), q = L.latLng(points[k+1]);
      const lat = p.lat + (q.lat-p.lat)*(i-k), lon = p.lng + (q.lng-p.lng)*(i-k);
      let x, y, visible = true;
      if (offlineGlobe) {
        const {width, height, camera} = offlineGlobe;
        const basis = OfflineGlobeSurface.basis(camera), v = OfflineGlobeSurface.vector(lat,lon);
        const dot = a => a[0]*v[0]+a[1]*v[1]+a[2]*v[2];
        const r = OfflineGlobeSurface.radius(camera,width,height);
        visible = dot(basis.front) >= 0;
        x = width/2 + r*dot(basis.right);
        y = height/2 - r*dot(basis.up);
      } else {
        const wrap = Math.round((map.getCenter().lng-lon)/360);
        ({x,y} = map.latLngToContainerPoint([lat,lon+wrap*360]));
      }
      light.hidden = !visible;
      light.style.opacity = Math.min(1, u*10, (1-u)*10);
      light.style.transform = `translate3d(${x}px,${y}px,0)`;
      frame = requestAnimationFrame(tick);
    }
    frame = requestAnimationFrame(tick);
  }
  function fill(select, label, options) {
    const previous = select.value;
    select.replaceChildren(new Option(label,""), ...options.map(s => new Option(s,s)));
    select.setAttribute("aria-label", label);
    if (options.includes(previous)) select.value = previous;
  }
  function update() {
    stop();
    collapse(panel.classList.contains("compact"));
    search.placeholder = isEnglish() ? "Flight, airport or city" : "搜索航班号、机场或城市";
    search.setAttribute("aria-label", search.placeholder);
    play.title = isEnglish() ? "Replay flights" : "重播航迹";
    play.setAttribute("aria-label", play.title);
    const names = state.flights.map(f => airlineInfo(f.airline,f.airlineName).name);
    fill(airline,tr("全部航空公司"),[...new Set(names)].sort());
    fill(year,tr("全部年份"),[...new Set(state.flights.map(f=>f.date.slice(0,4)))].sort().reverse());
    const order = sort.value || "date-desc";
    sort.replaceChildren(...Array.from($("log-sort").options, o => new Option(o.textContent,o.value)));
    sort.value = order;
    sort.setAttribute("aria-label", isEnglish() ? "Sort" : "排序");
    rows = filteredFlights({q:search.value, airline:airline.value, year:year.value, sort:order});
    if (selection && !rows.some(f => matchesMapDrawer(f,selection))) selection = null;
    renderCards();
  }
  function renderCards() {
    const shown = selection ? rows.filter(f => matchesMapDrawer(f,selection)) : rows;
    const title = selection ? [selection.a,selection.b].filter(Boolean).join(" ↔ ") :
      (isEnglish() ? "All flights" : "所有航班");
    $("win-count").textContent = title + " · " + shown.length;
    clearButton.hidden = !selection;
    clearButton.setAttribute("aria-label", isEnglish() ? "Clear selection" : "清除选择");
    const offset = cards.scrollTop;
    cards.innerHTML = shown.length ? shown.map(routeTicketHTML).join("") :
      '<p>' + tr(state.flights.length ? "没有匹配的航班" : "还没有飞行记录") + '</p>';
    cards.scrollTop = offset;
    play.disabled = !rows.length || reduced.matches;
  }
  function select(a,b) {
    stop();
    offlineGlobe?.hideTip();
    selection = {a,b};
    collapse(false);
    renderCards();
    cards.scrollTop = 0;
    if (b) replay(rows.filter(f => matchesMapDrawer(f,selection)));
  }
  function clear() {
    stop();
    if (selection) {
      selection = null;
      renderCards();
    }
  }
  clearButton.onclick = clear;
  function filter() {
    selection = null;
    if (drawerList || drawerFlightId) closeDrawer();
    update();
    cards.scrollTop = 0;
    renderMapRoutes();
    renderHUD();
  }
  search.oninput = airline.onchange = year.onchange = sort.onchange = filter;
  reduced.addEventListener("change",update);
  cards.onclick = e => {
    const id = e.target.closest(".route-ticket")?.dataset.id;
    const f = rows.find(item => item.id === id);
    if (!f) return;
    const aps = getAirports();
    if (aps[f.dep] && aps[f.arr]) focusFlightOnMap(aps[f.dep],aps[f.arr]);
    if (e.target.closest(".rt-foot") || e.detail === 0) return openDrawer(id);
    selection = {a:f.dep,b:f.arr};
    renderCards();
    const active = Array.from(cards.children).find(el => el.dataset.id === id);
    active?.setAttribute("aria-current","true");
    active?.scrollIntoView({block:"nearest"});
    replay([f]);
  };
  play.onclick = () => frame ? stop() : replay(rows);
  document.addEventListener("keydown", e => {
    if (e.key === "Escape" && !drawerEl.classList.contains("show") && !document.querySelector(".modal-wrap.show")) clear();
    if (!e.ctrlKey || e.altKey || document.querySelector(".modal-wrap.show")) return;
    const code = e.code;
    if (code === "KeyF") { switchView("map"); search.focus(); }
    else if (code === "KeyI") switchView("stats");
    else if (code === "Comma") $("btn-settings").click();
    else if (code === "KeyN" && e.shiftKey) $("btn-add").click();
    else return;
    e.preventDefault();
  });
  window.flightPanel = {update, select, clear, flights: () => rows};
  filter();
})();
