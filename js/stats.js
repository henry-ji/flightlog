/* ============ 统计页 ============ */
function esc(s) {
  return String(s == null ? "" : s).replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

/* 机型 → 厂商（一级）/ 系列（二级）。A318/A319/A320/A321 同属 A320 系列；波音按 7xx 归系列。 */
function aircraftClass(name) {
  const s = String(name || "").toUpperCase().trim();
  if (!s || s === tr("未知机型")) return { maker: tr("其他"), family: tr("未知") };
  let maker;
  if (/AIRBUS/.test(s) || /^A\d/.test(s)) maker = tr("空客");
  else if (/BOEING/.test(s) || /^B?7\d/.test(s)) maker = tr("波音");
  else maker = tr("其他");
  let family;
  if (maker === tr("空客")) {
    const m = s.match(/A(\d{3})/);
    if (m && ["318", "319", "320", "321"].includes(m[1])) family = tr("A320系列");
    else if (m) family = "A" + m[1] + tr("系列");
    else family = tr("其他空客");
  } else if (maker === tr("波音")) {
    const m = s.match(/7\d{2}/);
    family = m ? m[0] + tr("系列") : tr("其他波音");
  } else {
    family = tr("其他");
  }
  return { maker, family };
}

/* 机型简称 → IATA 风格三字码（738/77W/32N…）；无法识别时退回去厂商名 */
function aircraftShort(name) {
  const s = String(name || "").trim();
  if (!s || s === tr("未知机型")) return "";
  const up = s.toUpperCase();
  const v = (up.match(/-(\d{1,2})00/) || [])[1];
  const neo = /NEO|NX|ACF|N$/.test(up);
  let m = up.match(/A3(\d{2})/);
  if (m) {
    const f = m[1];
    if (f === "20") return neo ? "32N" : "320";
    if (f === "21") return neo ? "32Q" : "321";
    if (f === "19") return neo ? "31N" : "319";
    if (f === "18") return "318";
    if (f === "30") return neo ? (v === "9" ? "339" : "338") : v === "2" ? "332" : v === "3" ? "333" : "330";
    if (f === "40") return { 2: "342", 3: "343", 5: "345", 6: "346" }[v] || "340";
    if (f === "50") return v === "10" ? "351" : "359";
    if (f === "80") return "388";
  }
  m = up.match(/7(\d{2})/);
  if (m) {
    const f = m[1];
    const max = up.match(/MAX\s*(\d+)/);
    if (max) return { 7: "7M7", 8: "7M8", 9: "7M9", 10: "7MJ" }[max[1]] || "7M" + max[1];
    if (f === "37") return { 6: "736", 7: "737", 8: "738", 9: "739" }[v] || "737";
    if (f === "77") {
      if (/LR/.test(up)) return "77L";
      if (v === "3") return /ER/.test(up) ? "77W" : "773";
      if (v === "8") return "778";
      if (v === "9") return "779";
      return "772";
    }
    if (f === "87") { const d = (up.match(/787-(\d+)/) || [])[1]; return d === "10" ? "781" : d === "9" ? "789" : "788"; }
    if (f === "47") return /SP/.test(up) ? "74L" : { 1: "741", 2: "742", 3: "743", 4: "744", 8: "748" }[v] || "747";
    if (f === "67") return { 2: "762", 3: "763", 4: "764" }[v] || "767";
    if (f === "57") return { 2: "752", 3: "753" }[v] || "757";
    return "7" + f;
  }
  if (/ARJ21/.test(up)) return "AJ27";
  return up.replace(/^(AIRBUS|BOEING|COMAC|空客|波音|中国商飞|商飞)\s*/, "").replace(/\s+/g, " ").trim() || s;
}

function computeStats(flights, airports) {
  const totalMin = flights.reduce((s, f) => s + (f.durationMin || 0), 0);
  const totalKm = flights.reduce((s, f) => s + (f.distanceKm || 0), 0);
  const airlines = {}, aircraft = {}, airportsCount = {}, countries = new Set(), routes = {}, years = {};
  let longest = null, shortest = null;
  for (const f of flights) {
    const al = airlineInfo(f.airline, f.airlineName);
    const alKey = al.name;
    airlines[alKey] = airlines[alKey] || { ...al, count: 0, min: 0, km: 0 };
    airlines[alKey].count++; airlines[alKey].min += f.durationMin || 0; airlines[alKey].km += f.distanceKm || 0;
    const ac = f.aircraft || tr("未知机型");
    aircraft[ac] = aircraft[ac] || { count: 0, min: 0 };
    aircraft[ac].count++; aircraft[ac].min += f.durationMin || 0;
    for (const code of [f.dep, f.arr]) {
      airportsCount[code] = (airportsCount[code] || 0) + 1;
      const ap = airports[code];
      if (ap) countries.add(ap.country);
    }
    const rk = [f.dep, f.arr].sort().join("-");
    routes[rk] = routes[rk] || { dep: f.dep, arr: f.arr, count: 0, km: f.distanceKm || 0 };
    routes[rk].count++;
    const y = f.date.slice(0, 4);
    years[y] = years[y] || { count: 0, min: 0, km: 0 };
    years[y].count++; years[y].min += f.durationMin || 0; years[y].km += f.distanceKm || 0;
    if (!longest || (f.durationMin || 0) > (longest.durationMin || 0)) longest = f;
    if (!shortest || (f.durationMin || 0) < (shortest.durationMin || 0)) shortest = f;
  }
  const dom = flights.filter(f => {
    const a = airports[f.dep], b = airports[f.arr];
    return a && b && a.country === b.country;
  }).length;
  const actFlights = flights.filter(f => f.arrDelayMin != null || f.depDelayMin != null);
  const arrKnown = flights.filter(f => f.arrDelayMin != null);
  const onTime = arrKnown.filter(f => f.arrDelayMin <= 15).length;
  const delaySum = arrKnown.reduce((s, f) => s + f.arrDelayMin, 0);
  const maxDelay = arrKnown.length ? Math.max(...arrKnown.map(f => f.arrDelayMin)) : null;
  const early = arrKnown.filter(f => f.arrDelayMin < 0).length;
  const actMinList = flights.filter(f => f.actualDurationMin != null).map(f => f.actualDurationMin);
  const acTree = {};
  for (const [name, v] of Object.entries(aircraft)) {
    const { maker, family } = aircraftClass(name);
    const mk = acTree[maker] || (acTree[maker] = { maker, count: 0, min: 0, families: {} });
    mk.count += v.count; mk.min += v.min;
    const fm = mk.families[family] || (mk.families[family] = { family, count: 0, min: 0, models: [] });
    fm.count += v.count; fm.min += v.min;
    fm.models.push({ name, count: v.count, min: v.min });
  }
  const aircraftTree = Object.values(acTree).map(mk => {
    mk.families = Object.values(mk.families).map(fm => {
      fm.models.sort((a, b) => b.count - a.count || b.min - a.min || a.name.localeCompare(b.name));
      return fm;
    }).sort((a, b) => b.count - a.count || b.min - a.min || a.family.localeCompare(b.family));
    return mk;
  }).sort((a, b) => b.count - a.count || a.maker.localeCompare(b.maker));
  return {
    totalMin, totalKm,
    airlineList: Object.values(airlines).sort((a, b) => b.count - a.count || b.min - a.min),
    aircraftList: Object.entries(aircraft).map(([name, v]) => ({ name, ...v })).sort((a, b) => b.count - a.count || b.min - a.min),
    aircraftTree,
    airportList: Object.entries(airportsCount).map(([code, count]) => ({ code, count, ap: airports[code] })).sort((a, b) => b.count - a.count),
    countries: countries.size,
    routeList: Object.values(routes).sort((a, b) => b.count - a.count || b.km - a.km),
    years, dom, intl: flights.length - dom, longest, shortest,
    actCount: actFlights.length, arrKnown: arrKnown.length, onTime,
    otp: arrKnown.length ? onTime / arrKnown.length : null,
    avgDelay: arrKnown.length ? delaySum / arrKnown.length : null,
    maxDelay, early,
    actTotalMin: actMinList.reduce((s, m) => s + m, 0),
    worstDelay: arrKnown.slice().sort((a, b) => b.arrDelayMin - a.arrDelayMin)[0] || null
  };
}

function statsYearChart(years) {
  const keys = Object.keys(years).sort();
  if (!keys.length) return "";
  const y0 = +keys[0], y1 = +keys[keys.length - 1];
  const all = [];
  for (let y = y0; y <= y1; y++) all.push({ year: y, ...(years[y] || { count: 0, min: 0, km: 0 }) });
  const max = Math.max(...all.map(a => a.count), 1);
  const W = 560, H = 210, pad = 34, bw = Math.min(64, (W - pad * 2) / all.length * 0.52);
  const step = (W - pad * 2) / all.length;
  let bars = "", labels = "", grid = "";
  for (let g = 0; g <= 3; g++) {
    const gy = H - 30 - (H - 60) * g / 3;
    grid += `<line x1="${pad}" y1="${gy}" x2="${W - pad}" y2="${gy}" stroke="rgba(143,163,191,.14)" stroke-dasharray="3 5"/>`;
  }
  all.forEach((a, i) => {
    const x = pad + step * i + step / 2;
    const h = (H - 60) * a.count / max;
    const y = H - 30 - h;
    bars += `<rect x="${x - bw / 2}" y="${y}" width="${bw}" height="${Math.max(h, 2)}" rx="6" fill="url(#barGrad)" opacity="${a.count ? 1 : 0.25}">
      <animate attributeName="height" from="0" to="${Math.max(h, 2)}" dur="0.7s" fill="freeze" calcMode="spline" keySplines="0.2 0.8 0.2 1"/>
      <animate attributeName="y" from="${H - 30}" to="${y}" dur="0.7s" fill="freeze" calcMode="spline" keySplines="0.2 0.8 0.2 1"/></rect>`;
    if (a.count) bars += `<text x="${x}" y="${y - 8}" text-anchor="middle" class="svg-num" fill="#38e1ff">${a.count}</text>`;
    labels += `<text x="${x}" y="${H - 8}" text-anchor="middle" class="svg-lab">${a.year}</text>`;
    if (a.count) labels += `<text x="${x}" y="${H - 30 + 0}" text-anchor="middle" class="svg-lab2" dy="0"></text>`;
  });
  return `<svg viewBox="0 0 ${W} ${H}" class="chart-svg" role="img" aria-label="${tr("年度航班数量")}">
    <defs><linearGradient id="barGrad" x1="0" y1="1" x2="0" y2="0">
      <stop offset="0" stop-color="#1273b8"/><stop offset="1" stop-color="#38e1ff"/>
    </linearGradient></defs>${grid}${bars}${labels}</svg>`;
}

function statsDonut(dom, intl) {
  const total = dom + intl || 1;
  const C = 2 * Math.PI * 54;
  const domLen = C * dom / total;
  return `<svg viewBox="0 0 160 160" class="donut-svg" role="img" aria-label="${tr("国内国际占比")}">
    <circle cx="80" cy="80" r="54" fill="none" stroke="rgba(143,163,191,.15)" stroke-width="16"/>
    <circle cx="80" cy="80" r="54" fill="none" stroke="#ff9f43" stroke-width="16"
      stroke-dasharray="${C - domLen} ${domLen}" stroke-dashoffset="${-domLen}" stroke-linecap="butt" transform="rotate(-90 80 80)"/>
    <circle cx="80" cy="80" r="54" fill="none" stroke="#38e1ff" stroke-width="16"
      stroke-dasharray="${domLen} ${C - domLen}" stroke-linecap="butt" transform="rotate(-90 80 80)"/>
    <text x="80" y="74" text-anchor="middle" class="donut-big">${total}</text>
    <text x="80" y="96" text-anchor="middle" class="donut-sub">${tr("段航程")}</text>
  </svg>`;
}

function renderStats(flights, airports) {
  if (!flights.length) {
    return `<div class="empty-state"><div class="empty-icon">✈</div><h3>${tr("还没有飞行记录")}</h3><p>${tr("点击右上角「记录航班」，开启你的航迹。")}</p></div>`;
  }
  const st = computeStats(flights, airports);
  const days = Math.floor(st.totalMin / 1440), hours = Math.floor(st.totalMin % 1440 / 60), mins = st.totalMin % 60;
  const earthLaps = (st.totalKm / 40075).toFixed(2);
  const maxAl = Math.max(...st.airlineList.map(a => a.count), 1);
  const maxAc = Math.max(...st.aircraftList.map(a => a.count), 1);
  const maxMaker = Math.max(...st.aircraftTree.map(m => m.count), 1);
  const maxFam = Math.max(...st.aircraftTree.flatMap(m => m.families.map(f => f.count)), 1);
  const maxAp = Math.max(...st.airportList.map(a => a.count), 1);

  const hero = `
  <div class="stat-hero">
    <div class="hero-tile lg lg--lite hero-main">
      <span class="hero-label">${tr("总飞行时长")}</span>
      <span class="hero-value">${days ? `<em>${days}</em>${tr("天")}` : ""}<em>${hours}</em>${tr("小时")}<em>${mins}</em>${tr("分")}</span>
      <span class="hero-sub">${tr("相当于不间断飞行 {0} 小时", (st.totalMin / 60).toFixed(1))}</span>
    </div>
    <div class="hero-tile lg lg--lite hero-km">
      <span class="hero-label">${tr("总飞行距离")}</span>
      <span class="hero-value"><em>${fmtKm(st.totalKm)}</em> km</span>
      <span class="hero-sub">${tr("≈ 绕赤道")} <b>${earthLaps}</b> ${tr("圈 · 地月距离的 {0} 倍", (st.totalKm / 384400).toFixed(2))}</span>
    </div>
    <div class="hero-tile lg lg--lite"><span class="hero-label">${tr("航班")}</span><span class="hero-value"><em>${flights.length}</em> ${tr("段")}</span><span class="hero-sub">${tr("{0} 国内 · {1} 国际/地区", st.dom, st.intl)}</span></div>
    <div class="hero-tile lg lg--lite"><span class="hero-label">${tr("航空公司")}</span><span class="hero-value"><em>${st.airlineList.length}</em> ${tr("家")}</span><span class="hero-sub">${tr("最常乘坐 {0}", esc(st.airlineList[0].short))}</span></div>
    <div class="hero-tile lg lg--lite"><span class="hero-label">${tr("机型")}</span><span class="hero-value"><em>${st.aircraftList.length}</em> ${tr("种")}</span><span class="hero-sub">${tr("最常乘坐 {0}", esc(st.aircraftList[0].name))}</span></div>
    <div class="hero-tile lg lg--lite"><span class="hero-label">${tr("足迹")}</span><span class="hero-value"><em>${st.airportList.length}</em> ${tr("机场")}</span><span class="hero-sub">${tr("覆盖 {0} 个国家/地区", st.countries)}</span></div>
    ${st.arrKnown ? `<div class="hero-tile lg lg--lite hero-otp"><span class="hero-label">${tr("到达准点率")}</span><span class="hero-value"><em>${Math.round(st.otp * 100)}</em> %</span><span class="hero-sub">${tr("准点 {0}/{1} · 平均 {2}{3} 分", st.onTime, st.arrKnown, st.avgDelay > 0 ? "+" : "", Math.round(st.avgDelay))}</span></div>` : ""}
  </div>`;

  const yearSec = `
  <section class="stat-card lg lg--lite span2">
    <header><h3>${tr("年度航迹")}</h3><span class="card-tag">${tr("按起飞年份")}</span></header>
    ${statsYearChart(st.years)}
    <div class="year-meta">${Object.keys(st.years).sort().map(y =>
      `<span><b>${y}</b> ${tr("{0} 段 · {1} km", st.years[y].count, fmtKm(st.years[y].km))}</span>`).join("")}</div>
  </section>`;

  const donutSec = `
  <section class="stat-card lg lg--lite">
    <header><h3>${tr("国内 / 国际")}</h3></header>
    <div class="donut-wrap">${statsDonut(st.dom, st.intl)}
      <ul class="donut-legend">
        <li><i style="background:#38e1ff"></i>${tr("国内航线")} <b>${st.dom}</b> ${tr("段")}</li>
        <li><i style="background:#ff9f43"></i>${tr("国际/地区")} <b>${st.intl}</b> ${tr("段")}</li>
      </ul>
    </div>
  </section>`;

  const airlineSec = `
  <section class="stat-card lg lg--lite span2">
    <header><h3>${tr("航空公司")}</h3><span class="card-tag">${tr("{0} 家", st.airlineList.length)}</span></header>
    <ul class="rank-list">${st.airlineList.map(a => `
      <li>
        <span class="rank-chip" style="--c:var(--al-${a.code}, ${a.color})">${esc(a.code)}</span>
        <span class="rank-name">${esc(a.name)}</span>
        <span class="rank-bar"><i style="width:${a.count / maxAl * 100}%;background:linear-gradient(90deg,color-mix(in srgb, var(--al-${a.code}, ${a.color}) 33%, transparent), var(--al-${a.code}, ${a.color}))"></i></span>
        <span class="rank-val">${tr("{0} 段", a.count)}<small>${fmtDuration(a.min)}</small></span>
      </li>`).join("")}
    </ul>
  </section>`;

  const aircraftSec = `
  <section class="stat-card lg lg--lite">
    <header><h3>${tr("机型档案")}</h3><span class="card-tag">${tr("{0} 种 · {1} 家", st.aircraftList.length, st.aircraftTree.length)}</span></header>
    <div class="ac-tree">
      ${st.aircraftTree.map(mk => `
      <details class="ac-maker">
        <summary>
          <span class="ac-twist"></span>
          <span class="ac-label">${esc(mk.maker)}</span>
          <span class="rank-bar"><i style="width:${mk.count / maxMaker * 100}%;background:linear-gradient(90deg,#3ddc9755,#3ddc97)"></i></span>
          <span class="rank-val">${tr("{0} 次", mk.count)}<small>${fmtDuration(mk.min)}</small></span>
        </summary>
        <div class="ac-fams">
          ${mk.families.map(fm => `
          <details class="ac-fam">
            <summary>
              <span class="ac-twist"></span>
              <span class="ac-label mono">${esc(fm.family)}</span>
              <span class="rank-bar"><i style="width:${fm.count / maxFam * 100}%;background:linear-gradient(90deg,#3ddc9744,#3ddc97cc)"></i></span>
              <span class="rank-val">${tr("{0} 次", fm.count)}<small>${tr("{0} 种", fm.models.length)}</small></span>
            </summary>
            <ul class="rank-list compact ac-models">
              ${fm.models.map(a => `
              <li>
                <span class="rank-name mono">${esc(a.name)}</span>
                <span class="rank-bar"><i style="width:${a.count / maxAc * 100}%;background:linear-gradient(90deg,#3ddc9755,#3ddc97)"></i></span>
                <span class="rank-val">${tr("{0} 次", a.count)}<small>${fmtDuration(a.min)}</small></span>
              </li>`).join("")}
            </ul>
          </details>`).join("")}
        </div>
      </details>`).join("")}
    </div>
  </section>`;

  const airportSec = `
  <section class="stat-card lg lg--lite">
    <header><h3>${tr("常用机场")}</h3><span class="card-tag">${tr("按起降次数")}</span></header>
    <ul class="rank-list compact ap">${st.airportList.slice(0, 8).map(a => `
      <li>
        <span class="rank-chip small" style="--c:#38e1ff">${esc(a.code)}</span>
        <span class="rank-name">${esc(a.ap ? a.ap.city : a.code)}</span>
        <span class="rank-bar"><i style="width:${a.count / maxAp * 100}%;background:linear-gradient(90deg,#8b9dff55,#8b9dff)"></i></span>
        <span class="rank-val">${tr("{0} 次", a.count)}</span>
      </li>`).join("")}
    </ul>
  </section>`;

  const arrKnown = flights.filter(f => f.arrDelayMin != null);
  const buckets = [
    { label: tr("提前到达"), color: "#3ddc97", n: arrKnown.filter(f => f.arrDelayMin < 0).length },
    { label: tr("准点 ≤15分"), color: "#38e1ff", n: arrKnown.filter(f => f.arrDelayMin >= 0 && f.arrDelayMin <= 15).length },
    { label: tr("延误 16–60分"), color: "#ffb454", n: arrKnown.filter(f => f.arrDelayMin > 15 && f.arrDelayMin <= 60).length },
    { label: tr("延误 >1小时"), color: "#ff5d6c", n: arrKnown.filter(f => f.arrDelayMin > 60).length }
  ];
  const otpSec = st.arrKnown ? `
  <section class="stat-card lg lg--lite span2 otp-card">
    <header><h3>${tr("准点率与延误")}</h3><span class="card-tag">${tr("{0}/{1} 段已记录实际时间", st.actCount, flights.length)}</span></header>
    <div class="otp-main">
      <div class="otp-gauge">
        <svg viewBox="0 0 120 120" role="img" aria-label="${tr("到达准点率 {0}%", Math.round(st.otp * 100))}">
          <circle cx="60" cy="60" r="48" fill="none" stroke="rgba(143,163,191,.15)" stroke-width="11"/>
          <circle cx="60" cy="60" r="48" fill="none" stroke="url(#otpGrad)" stroke-width="11" stroke-linecap="round"
            stroke-dasharray="${2 * Math.PI * 48 * st.otp} ${2 * Math.PI * 48}" transform="rotate(-90 60 60)"/>
          <defs><linearGradient id="otpGrad" x1="0" y1="1" x2="1" y2="0">
            <stop offset="0" stop-color="#3ddc97"/><stop offset="1" stop-color="#38e1ff"/>
          </linearGradient></defs>
          <text x="60" y="58" text-anchor="middle" class="otp-num">${Math.round(st.otp * 100)}<tspan class="otp-pct">%</tspan></text>
          <text x="60" y="76" text-anchor="middle" class="otp-cap">${tr("到达准点率")}</text>
        </svg>
      </div>
      <div class="otp-stats">
        <div class="otp-stat"><span>${tr("平均到达偏差")}</span><b class="${delayClass(Math.round(st.avgDelay))}">${tr("{0}{1} 分", st.avgDelay > 0 ? "+" : "", Math.round(st.avgDelay))}</b></div>
        <div class="otp-stat"><span>${tr("提前到达")}</span><b class="ok">${tr("{0} 次", st.early)}</b></div>
        <div class="otp-stat"><span>${tr("最大延误")}</span><b class="${delayClass(st.maxDelay)}">${fmtDelay(st.maxDelay)}</b></div>
        <div class="otp-stat"><span>${tr("实际飞行总时长")}</span><b>${fmtDuration(st.actTotalMin)}</b></div>
      </div>
    </div>
    <div class="otp-bar" role="img" aria-label="${tr("到达偏差分布")}">${buckets.filter(b => b.n).map(b =>
      `<i style="width:${b.n / st.arrKnown * 100}%;background:${b.color}" title="${tr("{0} {1} 次", b.label, b.n)}"></i>`).join("")}</div>
    <ul class="otp-legend">${buckets.map(b => `<li><i style="background:${b.color}"></i>${b.label}<b>${b.n}</b></li>`).join("")}</ul>
    ${st.worstDelay && st.worstDelay.arrDelayMin > 0 ? `<p class="otp-worst">${tr("最延误航段")} <b class="mono">${esc(st.worstDelay.num)}</b> ${esc(st.worstDelay.dep)} ⟶ ${esc(st.worstDelay.arr)} · ${esc(st.worstDelay.date)} · <b class="late">${fmtDelay(st.worstDelay.arrDelayMin)}</b></p>` : ""}
  </section>` : `
  <section class="stat-card lg lg--lite span2 otp-card otp-empty">
    <header><h3>${tr("准点率与延误")}</h3><span class="card-tag">${tr("待记录")}</span></header>
    <p class="set-desc">${tr("还没有航段填写「实际起飞 / 实际到达」时间。在记录或编辑航班时补上这两个选填字段，这里就会生成准点率、平均延误与偏差分布。")}</p>
  </section>`;

  const routeSec = `
  <section class="stat-card lg lg--lite span2">
    <header><h3>${tr("高频航线")}</h3><span class="card-tag">TOP 5</span></header>
    <ul class="route-rank">${st.routeList.slice(0, 5).map((r, i) => {
      const a = airports[r.dep], b = airports[r.arr];
      return `<li>
        <span class="route-idx">${i + 1}</span>
        <span class="route-codes mono">${esc(r.dep)}<i class="route-arrow">⟶</i>${esc(r.arr)}</span>
        <span class="route-cities">${esc(a ? a.city : "?")} — ${esc(b ? b.city : "?")}</span>
        <span class="route-meta">${tr("{0} 次 · {1} km", r.count, fmtKm(r.km))}</span>
      </li>`;
    }).join("")}</ul>
  </section>`;

  const rec = (label, f, extra) => {
    if (!f) return "";
    const a = airports[f.dep], b = airports[f.arr];
    return `<div class="record-tile lg lg--lite">
      <span class="record-label">${label}</span>
      <span class="record-route mono">${esc(f.dep)} ⟶ ${esc(f.arr)}</span>
      <span class="record-cities">${esc(a ? a.city : "?")} — ${esc(b ? b.city : "?")}</span>
      <span class="record-val">${extra}</span>
      <span class="record-flight">${airlineLogoHTML(f.airline)}${esc(f.num)} · ${esc(f.date)}</span>
    </div>`;
  };
  const recordsSec = `
  <section class="stat-card lg lg--lite span3">
    <header><h3>${tr("飞行之最")}</h3></header>
    <div class="record-grid">
      ${rec(tr("最长航段"), st.longest, fmtDuration(st.longest.durationMin) + " · " + fmtKm(st.longest.distanceKm) + " km")}
      ${rec(tr("最短航段"), st.shortest, fmtDuration(st.shortest.durationMin) + " · " + fmtKm(st.shortest.distanceKm) + " km")}
      <div class="record-tile lg lg--lite">
        <span class="record-label">${tr("最常飞航线")}</span>
        <span class="record-route mono">${esc(st.routeList[0].dep)} ⟶ ${esc(st.routeList[0].arr)}</span>
        <span class="record-cities">${esc((airports[st.routeList[0].dep] || {}).city || "?")} — ${esc((airports[st.routeList[0].arr] || {}).city || "?")}</span>
        <span class="record-val">${tr("{0} 次往返/单程", st.routeList[0].count)}</span>
        <span class="record-flight">${tr("累计 {0} km", fmtKm(st.routeList[0].km * st.routeList[0].count))}</span>
      </div>
    </div>
  </section>`;

  return `<div class="stats-grid reveal">${hero}${yearSec}${donutSec}${airlineSec}${aircraftSec}${airportSec}${otpSec}${routeSec}${recordsSec}</div>`;
}