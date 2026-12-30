// A rounded lens samples inward along the local edge normal. The blue channel
// carries the clear rim mask so labels get a quieter background in the center.
(() => {
  // The IPC bridge identifies a desktop shell, not a WebKit renderer.
  const webkit = CSS.supports("-webkit-touch-callout", "none") ||
    (/Safari\//.test(navigator.userAgent) && !/(Chrome|Chromium|Edg|Electron)\//.test(navigator.userAgent));
  const canvasFallback = webkit || !CSS.supports("backdrop-filter", "url(#lens)");
  document.documentElement.classList.toggle("lg-canvas-fallback", canvasFallback);
  const make = (tag, attrs) => {
    const node = document.createElementNS("http://www.w3.org/2000/svg", tag);
    for (const [key, value] of Object.entries(attrs)) node.setAttribute(key, value);
    return node;
  };
  const svg = make("svg", {width: 0, height: 0, "aria-hidden": true});
  svg.style.position = "absolute";
  const defs = make("defs", {});
  svg.append(defs);
  document.body.append(svg);

  const scale = 64;
  function lensMap(w, h, radius) {
    const canvas = document.createElement("canvas");
    // Cap each axis separately to keep the narrow edge of wide controls smooth.
    const width = canvas.width = Math.min(192, Math.round(w));
    const height = canvas.height = Math.min(192, Math.round(h));
    const ctx = canvas.getContext("2d");
    const pixels = ctx.createImageData(width, height);
    const band = Math.min(19, Math.min(w, h) * .32);
    for (let y = 0; y < height; y++) {
      for (let x = 0; x < width; x++) {
        const px = (x + .5) * w / width - w / 2;
        const py = (y + .5) * h / height - h / 2;
        const dx = Math.abs(px) - w / 2 + radius;
        const dy = Math.abs(py) - h / 2 + radius;
        const ox = Math.max(dx, 0), oy = Math.max(dy, 0);
        const length = Math.hypot(ox, oy);
        const depth = radius - length - Math.min(Math.max(dx, dy), 0);
        const nx = length ? ox / length : Number(dx > dy);
        const ny = length ? oy / length : Number(dy >= dx);
        const t = Math.max(0, Math.min(1, depth / band));
        // Steep near the lip, then smoothly join the undistorted center.
        const shift = band * 1.6 * (1 - t) ** 2 * (1 + .35 * t);
        const i = 4 * (y * width + x);
        pixels.data[i] = 128 - Math.sign(px) * nx * shift * 254 / scale;
        pixels.data[i + 1] = 128 - Math.sign(py) * ny * shift * 254 / scale;
        pixels.data[i + 2] = 255 * (1 - t * t * (3 - 2 * t));
        pixels.data[i + 3] = 255;
      }
    }
    ctx.putImageData(pixels, 0, 0);
    return canvas.toDataURL();
  }

  // WKWebView: draw the refracted edges directly, without SVG backdrop filters.
  // Repaint only the tiles and route strokes behind each pane. No pixel
  // readback, duplicate requests or continuous render loop are needed.
  const samples = new Map();
  const reduced = matchMedia("(prefers-reduced-transparency: reduce), (prefers-contrast: more), (forced-colors: active)");
  const mapView = document.getElementById("view-map");
  const offlineMap = document.getElementById("offline-map");
  const drawer = document.getElementById("drawer");
  const drawerContent = document.getElementById("drawer-content");
  const snapshot = document.createElement("canvas");
  let frame = 0, captured = false, lastCapture = -Infinity;
  const globeActive = () => document.documentElement.dataset.basemap === "globe";
  function captureGlobe({ detail: { canvas, interactive } }) {
    if (reduced.matches || !globeActive() || !mapView.classList.contains("active")) return;
    const now = performance.now();
    if (interactive && captured && now - lastCapture < 34) return;
    // Copy while the WebGL backbuffer is valid. Keep one bounded map-only
    // snapshot for all controls instead of a readback or new draw per pane.
    const fit = Math.min(1, 960 / Math.max(canvas.width, canvas.height));
    const w = Math.round(canvas.width * fit), h = Math.round(canvas.height * fit);
    if (!w || !h) return;
    if (snapshot.width !== w) snapshot.width = w;
    if (snapshot.height !== h) snapshot.height = h;
    const ctx = snapshot.getContext("2d");
    ctx.drawImage(canvas, 0, 0, w, h);
    captured = true;
    lastCapture = now;
    schedulePaint();
  }
  function schedulePaint() {
    if (!frame && canvasFallback && !reduced.matches && mapView.classList.contains("active")) {
      frame = requestAnimationFrame(paint);
    }
  }
  // Subdivide only the rim. Each slice samples farther inside the pane
  // towards the lip, reversing direction at the fold. Keep the center clear.
  function slices(length, band) {
    const axis = [];
    const count = 6;
    for (let i = 0; i <= count; i++) {
      const t = i / count;
      const dst = Math.round(band * t);
      const src = dst + band * 1.5 * (1 - t) ** 2;
      axis.push([dst, src]);
    }
    const points = axis.concat(axis.slice().reverse().map(([d,s]) => [length-d, length-s]));
    return points.slice(1).map(([end,b], i) => {
      const [start,a] = points[i];
      const reverse = b < a;
      return {start: reverse ? -end : start, size: end-start, sign: reverse ? -1 : 1,
        from: Math.min(a,b), span: Math.max(.5, Math.abs(b-a))};
    });
  }
  const source = document.createElement("canvas");
  function refract(canvas) {
    const out = canvas.getContext("2d");
    const w = canvas.width, h = canvas.height;
    const band = Math.min(16, Math.floor(Math.min(w,h) * .29));
    const xs = slices(w,band), ys = slices(h,band);
    out.resetTransform();
    out.clearRect(0,0,w,h);
    for (const y of ys) for (const x of xs) {
      out.setTransform(x.sign,0,0,y.sign,0,0);
      out.drawImage(source, x.from,y.from,x.span,y.span, x.start,y.start,x.size,y.size);
    }
  }
  function paint() {
    frame = 0;
    if (reduced.matches || !mapView.classList.contains("active")) return;
    const globe = globeActive();
    const globeBox = globe && captured ? offlineMap.getBoundingClientRect() : null;
    const ink = globeBox && offlineMap.querySelector(".offline-globe-ink");
    const tiles = globe ? [] : Array.from(mapView.querySelectorAll(".leaflet-tile-loaded"), tile =>
      ({tile, box: tile.getBoundingClientRect()}));
    const routes = globe ? [] : Array.from(mapView.querySelectorAll("path.route-line"), path =>
      ({path, box: path.getBoundingClientRect()}));
    for (const [pane, canvas] of samples) {
      if (drawer.contains(pane) && !drawer.classList.contains("show")) continue;
      const r = pane.getBoundingClientRect();
      if (!r.width || !r.height || !canvas.width || (globe && !globeBox)) continue;
      if (source.width < canvas.width) source.width = canvas.width;
      if (source.height < canvas.height) source.height = canvas.height;
      const ctx = source.getContext("2d");
      ctx.resetTransform();
      ctx.clearRect(0, 0, canvas.width, canvas.height);
      const overlaps = b => b.right >= r.left && b.left <= r.right && b.bottom >= r.top && b.top <= r.bottom;
      if (globeBox && overlaps(globeBox)) {
        const args = [globeBox.left - r.left, globeBox.top - r.top, globeBox.width, globeBox.height];
        ctx.drawImage(snapshot, ...args);
        if (ink?.width) ctx.drawImage(ink, ...args);
      }
      for (const {tile, box} of tiles) {
        if (overlaps(box) && tile.naturalWidth) {
          ctx.drawImage(tile, box.left - r.left, box.top - r.top, box.width, box.height);
        }
      }
      for (const {path, box} of routes) {
        if (!overlaps(box)) continue;
        const m = path.getScreenCTM();
        if (!m) continue;
        const style = getComputedStyle(path);
        ctx.setTransform(m.a, m.b, m.c, m.d, m.e - r.left, m.f - r.top);
        ctx.lineWidth = parseFloat(style.strokeWidth);
        ctx.strokeStyle = style.stroke;
        ctx.globalAlpha = Number(style.strokeOpacity);
        ctx.lineCap = "round";
        ctx.setLineDash(style.strokeDasharray === "none" ? [] : style.strokeDasharray.split(",").map(parseFloat));
        ctx.lineDashOffset = parseFloat(style.strokeDashoffset);
        ctx.stroke(new Path2D(path.getAttribute("d")));
      }
      ctx.globalAlpha = 1;
      refract(canvas);
      if ((globeBox && overlaps(globeBox)) || tiles.some(t => overlaps(t.box))) {
        pane.dataset.lgRefraction = "canvas";
      } else if (pane.dataset.lgRefraction === "canvas") delete pane.dataset.lgRefraction;
    }
  }
  if (canvasFallback) {
    offlineMap.addEventListener("flightlog:globe-surface", captureGlobe);
    offlineMap.addEventListener("flightlog:globe-ink", schedulePaint);
    new MutationObserver(schedulePaint).observe(mapView, {attributes:true, attributeFilter:["class","style"]});
    new MutationObserver(schedulePaint).observe(drawer, {attributes:true, attributeFilter:["class","style"]});
    drawerContent.addEventListener("scroll", schedulePaint, {capture:true, passive:true});
    new MutationObserver(() => {
      for (const [pane, canvas] of samples) {
        const ctx = canvas.getContext("2d");
        ctx.resetTransform();
        ctx.clearRect(0, 0, canvas.width, canvas.height);
        if (pane.dataset.lgRefraction === "canvas") delete pane.dataset.lgRefraction;
      }
      schedulePaint();
    }).observe(document.documentElement, {attributes:true, attributeFilter:["data-basemap"]});
    reduced.addEventListener("change", schedulePaint);
    window.addEventListener("resize", schedulePaint);
  }

  const targets = "#win-panel, #win-panel .win-controls .lg, .main-nav, .basemap-switch, .map-fit, .map-hud, .map-legend, .top-actions .lg, .offline-globe-tools, .map-gesture-hint, #drawer, .modal.lg--thick";
  let nextId = 0;
  function attachLens(pane) {
    if (canvasFallback) {
      const canvas = document.createElement("canvas");
      canvas.className = "lg-sample";
      canvas.width = canvas.height = 0;
      canvas.setAttribute("aria-hidden", "true");
      pane.append(canvas);
      samples.set(pane, canvas);
      const observer = new ResizeObserver(() => {
        canvas.width = pane.offsetWidth;
        canvas.height = pane.offsetHeight;
        schedulePaint();
      });
      observer.observe(pane);
      return () => {
        observer.disconnect();
        samples.delete(pane);
        delete pane.dataset.lgRefraction;
        canvas.remove();
      };
    }
    const id = "lg-dist-" + nextId++;
    const filter = make("filter", {id, x: 0, y: 0, filterUnits: "userSpaceOnUse", primitiveUnits: "userSpaceOnUse", "color-interpolation-filters": "sRGB"});
    const map = make("feImage", {x: 0, y: 0, preserveAspectRatio: "none", result: "lens"});
    const normalize = make("feComponentTransfer", {in: "lens", result: "offsets"});
    for (const channel of ["R", "G"]) {
      normalize.append(make("feFunc" + channel, {type: "linear", slope: 255 / 254, intercept: -1 / 254}));
    }
    filter.append(map, normalize,
      make("feDisplacementMap", {in: "SourceGraphic", in2: "offsets", scale, xChannelSelector: "R", yChannelSelector: "G", result: "bent"}),
      make("feGaussianBlur", {in: "bent", stdDeviation: pane.matches(".modal") ? 7 : pane.matches(".drawer") ? 3.2 : 1.8, edgeMode: "duplicate", result: "soft"}),
      make("feColorMatrix", {in: "lens", values: "0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 1 0 0", result: "rim"}),
      make("feComposite", {in: "bent", in2: "rim", operator: "in", result: "clearEdge"}),
      make("feComposite", {in: "soft", in2: "rim", operator: "out", result: "center"}),
      make("feComposite", {in: "clearEdge", in2: "center", operator: "arithmetic", k2: 1, k3: 1})
    );
    defs.append(filter);
    let lastSize;
    const observer = new ResizeObserver(() => {
      const w = pane.offsetWidth, h = pane.offsetHeight;
      if (!w || !h) return;
      const radius = Math.min(parseFloat(getComputedStyle(pane).borderTopLeftRadius), w / 2, h / 2);
      const size = [w, h, radius].join(":");
      if (size === lastSize) return;
      lastSize = size;
      for (const node of [filter, map]) {
        node.setAttribute("width", w);
        node.setAttribute("height", h);
      }
      map.setAttribute("href", lensMap(w, h, radius));
      pane.style.setProperty("--lg-filter", "url(#" + id + ")");
      pane.dataset.lgRefraction = "svg";
    });
    observer.observe(pane);
    return () => {
      observer.disconnect();
      pane.style.removeProperty("--lg-filter");
      delete pane.dataset.lgRefraction;
      filter.remove();
    };
  }
  document.querySelectorAll(targets).forEach(attachLens);

  // Keep the drawer lens mounted across list/detail changes. Only visible
  // tickets need their own displacement map or a WebKit canvas.
  function observeCards(root, content) {
    const cardLenses = new Map();
    const visibleCards = new IntersectionObserver(entries => {
      for (const {target, isIntersecting} of entries) {
        if (isIntersecting && content.contains(target)) {
          if (!cardLenses.has(target)) cardLenses.set(target, attachLens(target));
        } else {
          cardLenses.get(target)?.();
          cardLenses.delete(target);
        }
      }
    }, {root});
    const refresh = () => {
      visibleCards.disconnect();
      for (const detach of cardLenses.values()) detach();
      cardLenses.clear();
      content.querySelectorAll("[data-lg-lens]").forEach(card => visibleCards.observe(card));
    };
    new MutationObserver(refresh).observe(content, {childList: true});
    refresh();
  }
  observeCards(drawer, drawerContent);
  const tickets = document.getElementById("win-tickets");
  if (tickets) observeCards(tickets, tickets);

  let offlineTip, detachTip;
  function syncOfflineTip() {
    const next = offlineMap.querySelector(".offline-globe-tip");
    if (next === offlineTip) return;
    detachTip?.();
    offlineTip = next;
    detachTip = next ? attachLens(next) : null;
  }
  new MutationObserver(syncOfflineTip).observe(offlineMap, {childList: true});
  syncOfflineTip();

  // Leaflet creates these panes on hover and removes them on mouseout.
  const lenses = new WeakMap();
  function connectLeaflet(instance) {
    const zoom = instance.getContainer().querySelector(".leaflet-control-zoom");
    if (zoom) attachLens(zoom);
    if (canvasFallback) {
      instance.on("move zoomend resize layeradd layerremove tooltipopen", schedulePaint);
      instance.getContainer().addEventListener("load", schedulePaint, true);
    }
    instance.on("tooltipopen", ({tooltip}) => {
      const pane = tooltip.getElement();
      if (pane?.matches(".flight-tip") && !lenses.has(tooltip)) lenses.set(tooltip, attachLens(pane));
    });
    instance.on("tooltipclose", ({tooltip}) => {
      lenses.get(tooltip)?.();
      lenses.delete(tooltip);
    });
  }
  if (map) connectLeaflet(map);
  else document.addEventListener("flightlog:leaflet-ready", e => connectLeaflet(e.detail), { once: true });
})();

// Track just the illuminated surface. Touch uses the same feedback as a pointer.
(() => {
  const reduced = matchMedia("(prefers-reduced-motion: reduce), (prefers-reduced-transparency: reduce), (prefers-contrast: more)");
  let pending, frame;
  function illuminate(event) {
    if (reduced.matches) return;
    const pane = event.target.closest?.(".lg--thin, .top-actions .lg");
    if (!pane) return;
    pending = {pane, x: event.clientX, y: event.clientY};
    if (frame) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      const {pane, x, y} = pending;
      const rect = pane.getBoundingClientRect();
      pane.style.setProperty("--mx", (x - rect.left) + "px");
      pane.style.setProperty("--my", (y - rect.top) + "px");
    });
  }
  document.addEventListener("pointermove", illuminate, {passive: true});
  document.addEventListener("pointerdown", illuminate, {passive: true});
})();
