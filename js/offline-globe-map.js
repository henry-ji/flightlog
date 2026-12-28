/* 本地地球交互与航迹标注。底图、航迹、机场共享同一球面坐标和正交投影。 */
(() => {
  "use strict";

  const DEFAULT = Object.freeze({ longitude: 108, latitude: 31, zoom: 1 });
  const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
  const lon180 = a => ((a + 180) % 360 + 360) % 360 - 180;
  const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  const norm = a => {
    const size = Math.hypot(...a);
    return size > 1e-9 ? a.map(v => v / size) : null;
  };
  const segmentDistance = (x, y, ax, ay, bx, by) => {
    const vx = bx - ax, vy = by - ay;
    const t = clamp(((x - ax) * vx + (y - ay) * vy) / (vx * vx + vy * vy || 1), 0, 1);
    return Math.hypot(x - ax - vx * t, y - ay - vy * t);
  };
  const cameraFor = (points, width, height, focused) => {
    if (!points.length) return { ...DEFAULT };
    const sum = [0, 0, 0];
    for (const p of points) for (let i = 0; i < 3; i++) sum[i] += p[i];
    let best = norm(sum) || points[0], center = best, score = -2;
    for (let step = 1; step <= 36; step++) {
      let far = points[0], distance = 2;
      for (const p of points) {
        const d = dot(center, p);
        if (d < distance) { distance = d; far = p; }
      }
      if (distance > score) { best = center; score = distance; }
      center = norm(center.map((v, i) => v + far[i] * .7 / step)) || center;
    }
    const camera = {
      longitude: Math.atan2(best[1], best[0]) * 180 / Math.PI,
      latitude: clamp(Math.asin(clamp(best[2], -1, 1)) * 180 / Math.PI, -89.99, 89.99),
      zoom: 1
    };
    if (score > 0) {
      const { right, up } = OfflineGlobeSurface.basis(camera);
      const aspect = width / Math.max(height, 1);
      let frac = .01;
      for (const p of points) frac = Math.max(frac,
        Math.abs(dot(right, p)) / Math.max(1, aspect), Math.abs(dot(up, p)) / Math.max(1, 1 / aspect));
      camera.zoom = clamp((aspect < 1 ? .63 : .69) / frac, 1, score < .55 ? 1.06 : focused ? 18 : 6);
    }
    return camera;
  };

  function envelope(points) {
    const mid = points[Math.floor(points.length / 2)];
    let cosine = 1;
    for (const p of points) cosine = Math.min(cosine, dot(mid, p));
    return { mid, spread: Math.acos(clamp(cosine, -1, 1)) + .025 };
  }

  class OfflineGlobeMap {
    constructor(host, options) {
      this.host = host;
      this.options = options;
      this.camera = { ...(options.camera || DEFAULT) };
      this.autoFit = !options.camera;
      this.routes = [];
      this.airports = [];
      this.visibleRoutes = [];
      this.visibleAirports = [];
      this.pointers = new Map();
      this.events = new AbortController();
      this.width = this.height = 0;
      this.frame = this.wheelTimer = 0;
      this.interactive = false;

      const surfaceHost = document.createElement("div");
      surfaceHost.className = "offline-globe-surface";
      surfaceHost.setAttribute("aria-hidden", "true");
      this.ink = document.createElement("canvas");
      this.ink.className = "offline-globe-ink";
      this.ink.setAttribute("aria-hidden", "true");
      this.tip = document.createElement("div");
      this.tip.className = "offline-globe-tip flight-tip lg lg--thin";
      this.tip.hidden = true;
      this.status = document.createElement("div");
      this.status.className = "offline-globe-status lg lg--thin";
      this.status.setAttribute("role", "status");
      this.status.textContent = tr("正在加载本地地球…");
      host.replaceChildren(surfaceHost, this.ink, this.tip, this.status);
      this.ctx = this.ink.getContext("2d");
      this.surface = new OfflineGlobeSurface(surfaceHost, {
        textureURL: options.textureURL,
        onFrame: (canvas, interactive) => {
          if (document.documentElement.classList.contains("lg-canvas-fallback")) {
            host.dispatchEvent(new CustomEvent("flightlog:globe-surface", { detail: { canvas, interactive } }));
          }
        }
      });
      this.surface.ready.then(available => {
        if (this.events.signal.aborted) return;
        this.status.hidden = available !== false;
        if (available === false) this.status.textContent = tr("本地地形未能加载，航迹仍可使用；可手动切换底图。");
        this.refresh();
      }).catch(() => {
        if (!this.events.signal.aborted) this.status.textContent = tr("无法加载本地地球。可从上方切换其他底图。");
      });
      this.listen();
      this.observer = new ResizeObserver(() => this.resize());
      this.observer.observe(host);
      this.resize();
    }

    getCamera() { return { ...this.camera }; }

    setData(routes, airports, allAirports = airports) {
      this.routes = routes.map(route => {
        const points = route.points.map(([lat, lon]) => OfflineGlobeSurface.vector(lat, lon));
        return { ...route, points, ...envelope(points) };
      });
      this.airports = airports.map(ap => ({ ...ap, point: OfflineGlobeSurface.vector(ap.lat, ap.lon) }));
      this.bounds = allAirports.map(ap => OfflineGlobeSurface.vector(ap.lat, ap.lon));
      this.hideTip();
      if (this.autoFit && this.bounds.length && this.width) this.fit();
      else this.refresh();
    }

    updateAirline(al) {
      for (const route of this.routes) {
        for (const entry of route.colors) if (entry.al.code === al.code) entry.al = al;
      }
      this.refresh();
    }

    fit(points) {
      const vertices = points
        ? points.map(([lat, lon]) => OfflineGlobeSurface.vector(lat, lon))
        : this.bounds || [];
      this.hideTip();
      this.camera = cameraFor(vertices, this.width, this.height, !!points);
      this.autoFit = !!(!points && !vertices.length);
      this.refresh();
    }

    resize() {
      const width = this.host.clientWidth, height = this.host.clientHeight;
      if (!width || !height) return;
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      if (width === this.width && height === this.height && dpr === this.dpr) return;
      this.width = width;
      this.height = height;
      this.dpr = dpr;
      this.ink.width = Math.round(width * dpr);
      this.ink.height = Math.round(height * dpr);
      this.surface.resize(width, height, dpr);
      if (this.autoFit && this.bounds?.length) this.fit();
      else this.refresh();
    }

    refresh() {
      if (!this.frame && this.width && this.host.clientWidth)
        this.frame = requestAnimationFrame(() => { this.frame = 0; this.paint(); });
    }

    paint() {
      if (!this.host.clientWidth) return;
      const { ctx, width, height, camera, interactive } = this;
      // Hover and carrier-filter changes only repaint the ink. Avoid rerasterizing
      // an unchanged globe (especially in the Canvas2D fallback).
      const surfaceKey = [width, height, this.dpr, camera.longitude, camera.latitude, camera.zoom, interactive].join("/");
      if (surfaceKey !== this.surfaceKey) {
        this.surfaceKey = surfaceKey;
        this.surface.render(camera, { interactive });
      }
      if (!ctx) return;
      const basis = OfflineGlobeSurface.basis(camera);
      const radius = OfflineGlobeSurface.radius(camera, width, height);
      const cx = width / 2, cy = height / 2;
      const maxAngle = Math.asin(clamp(Math.hypot(cx + 44, cy + 44) / radius, 0, 1));
      const visible = (x, y, margin = 18) => x > -margin && x < width + margin && y > -margin && y < height + margin;
      const projected = v => [cx + radius * dot(basis.right, v), cy - radius * dot(basis.up, v), dot(basis.front, v)];
      this.visibleRoutes = [];
      this.visibleAirports = [];
      ctx.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
      ctx.clearRect(0, 0, width, height);
      ctx.lineCap = "round";
      ctx.lineJoin = "round";
      for (const route of this.routes) {
        if (maxAngle + route.spread < Math.PI &&
            dot(basis.front, route.mid) + .000001 < Math.cos(maxAngle + route.spread)) continue;
        const path = new Path2D(), segments = [];
        let prev = null, joined = false;
        for (const v of route.points) {
          const p = projected(v);
          if (prev && (prev[2] >= 0 || p[2] >= 0)) {
            // 用正面/背面投影的同一段插值到零深度，禁止把背面点直接连在正面上。
            let a = prev, b = p;
            if (a[2] * b[2] < 0) {
              const t = a[2] / (a[2] - b[2]);
              const rim = [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
              if (a[2] < 0) a = rim;
              else b = rim;
            }
            const mightCross = (Math.max(a[0], b[0]) >= -12 && Math.min(a[0], b[0]) <= width + 12 &&
                Math.max(a[1], b[1]) >= -12 && Math.min(a[1], b[1]) <= height + 12);
            if (mightCross) {
              if (!joined || prev[2] < 0) path.moveTo(a[0], a[1]);
              path.lineTo(b[0], b[1]);
              segments.push([a[0], a[1], b[0], b[1]]);
              joined = p[2] >= 0;
            } else joined = false;
          } else joined = false;
          prev = p;
        }
        if (!segments.length) continue;
        const selected = this.hover?.item === route;
        const period = Math.max(44, route.colors.length * 17);
        let offset = 0;
        ctx.save();
        for (const { al, n } of route.colors) {
          const part = n / route.total * period;
          ctx.setLineDash(route.colors.length > 1 ? [part, period - part] : []);
          ctx.lineDashOffset = -offset;
          ctx.strokeStyle = al.color;
          ctx.lineWidth = (selected ? 3.5 : 2.3) + (al.color2 ? 1.4 : 0);
          ctx.globalAlpha = selected ? 1 : .89;
          if (!interactive && selected) {
            ctx.shadowColor = al.color;
            ctx.shadowBlur = 7;
          }
          ctx.stroke(path);
          if (al.color2) {
            ctx.shadowBlur = 0;
            ctx.strokeStyle = al.color2;
            ctx.lineWidth = selected ? 1.8 : 1.1;
            ctx.stroke(path);
          }
          offset += part;
        }
        ctx.restore();
        this.visibleRoutes.push({ item: route, segments, type: "route" });
      }

      const covered = [];
      const daylight = this.surface.daylight;
      const labelColor = daylight ? getComputedStyle(this.host).color : "#effbff";
      ctx.font = "600 11px ui-monospace, SFMono-Regular, Menlo, monospace";
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      for (const ap of this.airports) {
        const [x, y, z] = projected(ap.point);
        if (z < 0 || !visible(x, y)) continue;
        const r = this.hover?.item === ap ? 5.4 : 4.1;
        for (const [color, size] of [["#02091c88", r + 2], ["#eefbff", r], ["#177a9f", r - 1.6]]) {
          ctx.beginPath(); ctx.arc(x, y, size, 0, Math.PI * 2); ctx.fillStyle = color; ctx.fill();
        }
        const w = ctx.measureText(ap.code).width + 12;
        const rect = [x - w / 2, y - 25, w, 17];
        if (covered.length < 70 && visible(x, y - 12, 0) && !covered.some(([bx, by, bw, bh]) =>
            rect[0] < bx + bw + 3 && rect[0] + w + 3 > bx && rect[1] < by + bh + 3 && rect[1] + 20 > by)) {
          covered.push(rect);
          ctx.fillStyle = daylight ? "#ffffffda" : "#0c223fe6"; ctx.fillRect(...rect);
          ctx.fillStyle = labelColor; ctx.fillText(ap.code, x, rect[1] + 8.5);
          this.visibleAirports.push({ type: "airport", item: ap, x, y, rect });
        } else this.visibleAirports.push({ type: "airport", item: ap, x, y });
      }
      if (document.documentElement.classList.contains("lg-canvas-fallback")) {
        this.host.dispatchEvent(new Event("flightlog:globe-ink"));
      }
    }

    point(e) {
      const r = this.host.getBoundingClientRect();
      return [e.clientX - r.left, e.clientY - r.top];
    }

    hit(x, y) {
      for (const pin of this.visibleAirports) {
        const r = pin.rect;
        if ((r && x >= r[0] && x <= r[0] + r[2] && y >= r[1] && y <= r[1] + r[3]) ||
            Math.hypot(x - pin.x, y - pin.y) < 12) return pin;
      }
      let nearest = null, distance = 12;
      for (const route of this.visibleRoutes) for (const segment of route.segments) {
        const d = segmentDistance(x, y, ...segment);
        if (d < distance) { nearest = route; distance = d; }
      }
      return nearest;
    }

    showTip(hit, x, y) {
      if (!hit) { this.hideTip(); return; }
      if (hit.item !== this.hover?.item) {
        this.hover = hit;
        this.tip.innerHTML = this.options.tooltip(hit);
        this.tip.hidden = false;
        this.host.classList.add("has-globe-hit");
        this.refresh();
      }
      const width = this.tip.offsetWidth, height = this.tip.offsetHeight;
      this.tip.style.left = clamp(x - width / 2, 6, Math.max(6, this.width - width - 6)) + "px";
      this.tip.style.top = clamp(y > height + 18 ? y - height - 12 : y + 14, 6, Math.max(6, this.height - height - 6)) + "px";
    }

    hideTip() {
      if (!this.hover) return;
      this.hover = null;
      this.tip.hidden = true;
      this.host.classList.remove("has-globe-hit");
      this.refresh();
    }

    rotate(dx, dy) {
      this.autoFit = false;
      const k = 180 / Math.PI / Math.max(32, OfflineGlobeSurface.radius(this.camera, this.width, this.height));
      const scaleX = Math.max(.23, Math.cos(this.camera.latitude * Math.PI / 180));
      this.camera.longitude = lon180(this.camera.longitude - dx * k / scaleX);
      this.camera.latitude = clamp(this.camera.latitude + dy * k, -89.99, 89.99);
    }

    zoom(factor) {
      this.autoFit = false;
      this.camera.zoom = clamp(this.camera.zoom * factor, .72, 110);
    }

    setInteractive(value) {
      this.interactive = value;
      this.refresh();
    }

    listen() {
      const on = (type, fn, options = {}) => this.host.addEventListener(type, fn, { ...options, signal: this.events.signal });
      on("pointerdown", e => {
        if (e.button !== 0) return;
        this.host.setPointerCapture(e.pointerId);
        this.pointers.set(e.pointerId, this.point(e));
        this.dragged = this.pointers.size > 1;
        this.start = this.point(e);
        this.host.classList.add("is-globe-dragging");
        this.hideTip();
      });
      on("pointermove", e => {
        const p = this.point(e);
        if (!this.pointers.has(e.pointerId)) {
          if (!this.pointers.size && e.pointerType !== "touch") this.showTip(this.hit(...p), ...p);
          return;
        }
        const old = this.pointers.get(e.pointerId);
        this.pointers.set(e.pointerId, p);
        if (this.pointers.size > 1) {
          const second = [...this.pointers].find(([id]) => id !== e.pointerId)[1];
          const oldDistance = Math.hypot(old[0] - second[0], old[1] - second[1]);
          const newDistance = Math.hypot(p[0] - second[0], p[1] - second[1]);
          if (oldDistance > 2 && newDistance > 2) this.zoom(newDistance / oldDistance);
          this.rotate((p[0] - old[0]) / 2, (p[1] - old[1]) / 2);
        } else {
          if (!this.dragged && Math.hypot(p[0] - this.start[0], p[1] - this.start[1]) < 4) return;
          this.rotate(p[0] - old[0], p[1] - old[1]);
        }
        this.dragged = true;
        this.setInteractive(true);
      });
      const end = e => {
        if (!this.pointers.delete(e.pointerId) || this.pointers.size) return;
        this.host.classList.remove("is-globe-dragging");
        this.setInteractive(false);
        if (e.type === "pointerup" && !this.dragged) {
          const hit = this.hit(...this.point(e));
          if (hit) this.options.select(hit);
          else this.options.onEmptyClick?.();
        }
      };
      on("pointerup", end);
      on("pointercancel", end);
      on("lostpointercapture", end);
      on("pointerleave", () => this.hideTip());
      on("dblclick", e => {
        if (!this.hit(...this.point(e))) { this.zoom(1.6); this.refresh(); }
      });
      on("wheel", e => {
        e.preventDefault();
        this.hideTip();
        const now = performance.now(), gap = now - (this.lastWheel || 0);
        this.lastWheel = now;
        const trackpad = !e.ctrlKey && e.deltaMode === 0 &&
          (e.deltaX !== 0 || !Number.isInteger(e.deltaY) || Math.abs(e.deltaY) < 40 || gap < 60 && Math.abs(e.deltaY) < 70);
        if (trackpad) {
          const sign = this.options.panDirection() === "scroll" ? 1 : -1;
          this.rotate(sign * e.deltaX, sign * e.deltaY);
        } else {
          const dy = e.deltaY * (e.deltaMode === 1 ? 18 : e.deltaMode === 2 ? 90 : 1);
          this.zoom(Math.exp(clamp(-dy * (e.ctrlKey ? .012 : .0038), -.7, .7)));
        }
        this.setInteractive(true);
        clearTimeout(this.wheelTimer);
        this.wheelTimer = setTimeout(() => this.setInteractive(false), 140);
      }, { passive: false });
      const keys = { ArrowLeft: [34, 0], ArrowRight: [-34, 0], ArrowUp: [0, -34], ArrowDown: [0, 34] };
      on("keydown", e => {
        if (e.key in keys) this.rotate(...keys[e.key]);
        else if (e.key === "+" || e.key === "=") this.zoom(1.25);
        else if (e.key === "-" || e.key === "_") this.zoom(.8);
        else if (e.key === "Home") this.fit();
        else return;
        e.preventDefault();
        this.hideTip();
        this.refresh();
      });
    }

    destroy() {
      cancelAnimationFrame(this.frame);
      clearTimeout(this.wheelTimer);
      this.events.abort();
      this.observer.disconnect();
      this.surface.destroy();
      this.host.classList.remove("is-globe-dragging", "has-globe-hit");
      this.host.replaceChildren();
    }
  }
  window.OfflineGlobeMap = OfflineGlobeMap;
})();
