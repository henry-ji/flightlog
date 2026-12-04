/* ============ 航迹 FlightLog · 弹簧运动引擎 ============
   Apple《Designing Fluid Interfaces》的 Web 译法：
   - 弹簧以 damping ratio + response 描述，无固定时长，天然可中断；
   - 每次 retarget 从 presentation（当前屏幕值）与当前速度出发，反向不撞墙；
   - 手势释放用指数衰减投影落点，再交给弹簧继承速度；
   - 越界用 rubberband 渐进阻力，而非硬停。
   所有弹簧都会收敛停止：空闲时不留任何常驻动画。 */
"use strict";

const Motion = (() => {
  const reducedMQ = matchMedia("(prefers-reduced-motion: reduce)");
  const reg = new Map();

  function slot(el, key) {
    let m = reg.get(el);
    if (!m) { m = new Map(); reg.set(el, m); }
    let s = m.get(key);
    if (!s) { s = { v: 0, vel: 0, handle: null }; m.set(key, s); }
    return s;
  }

  /* 指数衰减投影（Apple 样例代码形式，非 v²/2a）：把释放速度换算成滑行距离 */
  function project(v, decel = 0.998) {
    return (v / 1000) * decel / (1 - decel);
  }
  function rubberband(overshoot, dimension, c = 0.55) {
    return (overshoot * dimension * c) / (dimension + c * Math.abs(overshoot));
  }

  function stop(el, key) {
    const s = slot(el, key);
    if (s.handle) s.handle.stop();
  }
  function set(el, key, v, apply) {
    stop(el, key);
    const s = slot(el, key);
    s.v = v; s.vel = 0;
    if (apply) apply(v, 0);
  }
  function value(el, key) { return slot(el, key).v; }

  /* 半隐式欧拉 + 子步积分，dt 钳制防止后台标签页回来时爆炸 */
  function animate(el, key, to, opts = {}) {
    const s = slot(el, key);
    if (s.handle) s.handle.stop();
    const damping = opts.damping ?? 1;
    const response = opts.response ?? .35;
    const apply = opts.apply || (() => {});
    const rest = opts.rest ?? .5;
    const restV = opts.restV ?? rest * 10;
    const onRest = opts.onRest;
    let v = opts.from != null ? opts.from : s.v;
    let vel = opts.velocity != null ? opts.velocity : s.vel;
    s.v = v; s.vel = vel;

    if (reducedMQ.matches) {
      /* 减弱动效：位移类直接落位，透明度类做短交叉淡入淡出 */
      if (opts.fade) {
        const from = v, t0 = performance.now(), dur = 160;
        let raf = 0, dead = false;
        const h = { stop() { dead = true; cancelAnimationFrame(raf); s.handle = null; } };
        s.handle = h;
        const step = now => {
          if (dead) return;
          const t = Math.min(1, (now - t0) / dur);
          v = from + (to - from) * t;
          s.v = v; s.vel = 0; apply(v, 0);
          if (t >= 1) { s.handle = null; onRest && onRest(); return; }
          raf = requestAnimationFrame(step);
        };
        raf = requestAnimationFrame(step);
        return h;
      }
      s.v = to; s.vel = 0; apply(to, 0); onRest && onRest();
      return null;
    }

    const w = 2 * Math.PI / response;
    const k = w * w, c = 2 * damping * w;
    let last = performance.now(), raf = 0, dead = false;
    const handle = {
      stop() { dead = true; cancelAnimationFrame(raf); s.handle = null; },
      get value() { return v; },
      get velocity() { return vel; }
    };
    s.handle = handle;
    const frame = now => {
      if (dead) return;
      const dt = Math.min((now - last) / 1000, .064);
      last = now;
      const steps = Math.max(1, Math.ceil(dt * 240));
      const h = dt / steps;
      for (let i = 0; i < steps; i++) {
        vel += (-k * (v - to) - c * vel) * h;
        v += vel * h;
      }
      s.v = v; s.vel = vel;
      apply(v, vel);
      if (Math.abs(v - to) < rest && Math.abs(vel) < restV) {
        s.v = to; s.vel = 0; apply(to, 0);
        s.handle = null;
        onRest && onRest();
        return;
      }
      raf = requestAnimationFrame(frame);
    };
    raf = requestAnimationFrame(frame);
    return handle;
  }

  /* 最近 ~90ms 的指针历史求释放速度（px/s），比单帧差分稳 */
  function velocityFrom(hist) {
    if (hist.length < 2) return 0;
    const now = hist[hist.length - 1][1];
    let i = hist.length - 1;
    while (i > 0 && now - hist[i - 1][1] < 90) i--;
    const [p0, t0] = hist[i], [p1, t1] = hist[hist.length - 1];
    const dt = (t1 - t0) / 1000;
    return dt > 0 ? (p1 - p0) / dt : 0;
  }

  /* 通用 1:1 拖拽：~10px 方向迟滞、setPointerCapture、抓握偏移、越界橡胶带。
     axis 'x'|'y'；sign=关闭方向；value() 读 presentation 值（可中断弹簧）；
     onChange(px, vel) 每帧写样式；onRelease(px, vel, moved) 决定提交/回弹。 */
  function attachDrag(el, o) {
    let pid = null, start = 0, base = 0, moved = false, hist = [];
    const coord = e => o.axis === "x" ? e.clientX : e.clientY;
    el.addEventListener("pointerdown", e => {
      if (pid !== null || !o.isActive()) return;
      if (e.pointerType === "mouse" && e.button !== 0) return;
      if (o.ignore && o.ignore(e)) return;
      pid = e.pointerId;
      start = coord(e);
      base = o.value();
      moved = false;
      hist = [[start, performance.now()]];
      try { el.setPointerCapture(pid); } catch (err) { /* 捕获失败仍跟踪 */ }
      o.onGrab && o.onGrab();
    });
    el.addEventListener("pointermove", e => {
      if (e.pointerId !== pid) return;
      const p = coord(e);
      const d = p - start;
      if (!moved) {
        if (Math.abs(d) < 10) return;
        moved = true;
        o.onStart && o.onStart();
      }
      hist.push([p, performance.now()]);
      if (hist.length > 8) hist.shift();
      const raw = base + d * o.sign;
      const px = raw < 0 ? -rubberband(-raw, o.dim) : raw;
      o.onChange(px, velocityFrom(hist) * o.sign);
    });
    const release = e => {
      if (e.pointerId !== pid) return;
      pid = null;
      const vel = velocityFrom(hist) * o.sign;
      o.onRelease(o.value(), vel, moved);
    };
    el.addEventListener("pointerup", release);
    el.addEventListener("pointercancel", release);
  }

  return { animate, stop, set, value, project, rubberband, attachDrag, get reduced() { return reducedMQ.matches; } };
})();