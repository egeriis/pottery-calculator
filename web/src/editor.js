// The profile editor: canvas, form fields and results panel for one design.
// Adapted from the original single-file Pottery Planner. The editor works on `state`,
// which is the open design (fired cm) plus this device's display preferences.
import {
  MAX_WALL_POINTS, ML_PER_FLOZ, G_PER_LB, DEFAULT_DESIGN, clone, sanitize, compute as computeDesign,
  hlen, autoHandle, segCtrl, bez, sampleOuter, maxRadius, scaleX,
} from './geometry.js';

const PREFS_KEY = 'pottery-prefs-v1';
const PREF_DEFAULTS = { view: 'fired', volUnit: 'ml', wUnit: 'g' };

export function createEditor({ onChange }) {
let state = { ...clone(DEFAULT_DESIGN), ...loadPrefs() };
let dragging = null, selected = -1, fit = null;
let editing = !isMobile();

const $ = id => document.getElementById(id);
const svg = $('canvas');

function isMobile() { return matchMedia('(max-width: 800px)').matches; }
function loadPrefs() {
  try { return { ...PREF_DEFAULTS, ...JSON.parse(localStorage.getItem(PREFS_KEY) || '{}') }; }
  catch { return { ...PREF_DEFAULTS }; }
}
function savePrefs() {
  const { view, volUnit, wUnit } = state;
  try { localStorage.setItem(PREFS_KEY, JSON.stringify({ view, volUnit, wUnit })); } catch {}
}
// Called after every edit; the library stores the design and schedules a sync.
function persist() {
  const { name, shrink, wall, floor, fill, density, trim, pts } = state;
  onChange(clone({ name, shrink, wall, floor, fill, density, trim, pts }));
}
const compute = (s = state) => computeDesign(s);

// ---------- shape edits (fired cm) ----------

const shrinkK = () => 1 / (1 - Math.min(state.shrink, 60) / 100);
const kPrimary = () => state.view === 'fired' ? 1 : shrinkK();
const kGhost = () => state.view === 'fired' ? shrinkK() : 1;

function maxHeight(pts) { let m = 0; for (const p of sampleOuter(pts, 24)) m = Math.max(m, p.y); return m; }
function setHeight(h) {
  const H = maxHeight(state.pts);
  if (h <= 0 || H <= 0) return;
  const f = h / H;
  state.pts.forEach(p => { p.y *= f; p.hin.dy *= f; p.hout.dy *= f; });
}
function setMaxRadius(R) {
  const pts = state.pts, n = pts.length;
  if (R <= 0) return;
  const endMax = Math.max(pts[0].x, pts[n - 1].x);
  if (n <= 2 || R <= endMax + 0.02) {
    const f = R / maxRadius(pts); pts.forEach(p => scaleX(p, f)); return;
  }
  for (let it = 0; it < 40; it++) {
    const m = maxRadius(pts);
    if (Math.abs(m - R) < 1e-4) break;
    const f = R / m; for (let i = 1; i < n - 1; i++) scaleX(pts[i], f);
  }
}

// Inside sizes depend on the wall in a way that is nearly, but not exactly, an offset,
// so nudge the matching outside size until the inside one lands on target.
function setInside(kind, target) {
  const pts = state.pts, rim = pts[pts.length - 1], base = pts[0];
  for (let it = 0; it < 8; it++) {
    const r = compute();
    if (!r.ok) return;
    const cur = { rim: r.inRimR * 2, max: r.inMaxR * 2, floor: r.inFloorR * 2, depth: r.depth }[kind];
    const d = target - cur;
    if (Math.abs(d) < 1e-4) break;
    if (kind === 'rim') rim.x = Math.max(0, rim.x + d / 2);
    else if (kind === 'floor') base.x = Math.max(0.3, base.x + d / 2);
    else if (kind === 'max') setMaxRadius(r.maxR + d / 2);
    else if (kind === 'depth') setHeight(Math.max(state.floor + 0.2, r.H + d));
  }
}

function movePoint(i, x, y) {
  const pts = state.pts, n = pts.length, p = pts[i];
  // Points go anywhere above the base line; the rim may reach the axis to close the form.
  // Only the base corner stays on the ground and away from the axis.
  if (i === 0) { p.x = Math.max(0.3, x); p.y = 0; }
  else { p.x = Math.max(0, x); p.y = Math.max(0, y); }
}

function moveHandle(i, side, x, y, breakSmooth) {
  const p = state.pts[i];
  p[side] = { dx: x - p.x, dy: y - p.y };
  if (breakSmooth) { p.type = 'sharp'; return; }
  const other = side === 'hout' ? 'hin' : 'hout';
  const isEnd = i === 0 || i === state.pts.length - 1;
  if (p.type === 'smooth' && !isEnd) {
    const L = hlen(p[side]) || 1, Lo = hlen(p[other]) || L;
    p[other] = { dx: -p[side].dx / L * Lo, dy: -p[side].dy / L * Lo };
  }
}

function pointMode(i) {
  const p = state.pts[i];
  return hlen(p.hin) < 1e-6 && hlen(p.hout) < 1e-6 ? 'straight' : p.type;
}
function setPointMode(i, mode) {
  const p = state.pts[i];
  if (!p) return;
  const isEnd = i === 0 || i === state.pts.length - 1;
  if (mode === 'straight') { p.type = 'sharp'; p.hin = { dx: 0, dy: 0 }; p.hout = { dx: 0, dy: 0 }; return; }
  if (pointMode(i) === 'straight') autoHandle(state.pts, i);
  p.type = isEnd ? 'smooth' : mode;
  if (mode === 'smooth' && !isEnd) {
    // line the handles up along their average direction, keeping each one's length
    const li = hlen(p.hin), lo = hlen(p.hout);
    if (li < 1e-6 || lo < 1e-6) { autoHandle(state.pts, i); return; }
    let dx = p.hout.dx / lo - p.hin.dx / li, dy = p.hout.dy / lo - p.hin.dy / li;
    const L = Math.hypot(dx, dy) || 1; dx /= L; dy /= L;
    p.hout = { dx: dx * lo, dy: dy * lo }; p.hin = { dx: -dx * li, dy: -dy * li };
  }
}

// Split segment i at t without changing the curve's shape (de Casteljau).
function splitSegment(i, t) {
  const pts = state.pts, c = segCtrl(pts, i);
  const L = (a, b) => ({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });
  const p01 = L(c[0], c[1]), p12 = L(c[1], c[2]), p23 = L(c[2], c[3]);
  const p012 = L(p01, p12), p123 = L(p12, p23), m = L(p012, p123);
  const a = pts[i], b = pts[i + 1];
  a.hout = { dx: p01.x - a.x, dy: p01.y - a.y };
  b.hin = { dx: p23.x - b.x, dy: p23.y - b.y };
  pts.splice(i + 1, 0, {
    x: Math.max(0.3, m.x), y: m.y, type: 'smooth',
    hin: { dx: p012.x - m.x, dy: p012.y - m.y }, hout: { dx: p123.x - m.x, dy: p123.y - m.y },
  });
  selected = i + 1;
}

function addPointAt(x, y, tol) {
  const pts = state.pts;
  if (pts.length - 2 >= MAX_WALL_POINTS) return false;
  let best = { d: Infinity };
  for (let i = 0; i < pts.length - 1; i++) {
    const c = segCtrl(pts, i);
    for (let j = 1; j < 100; j++) {
      const q = bez(c, j / 100), d = Math.hypot(q.x - x, q.y - y);
      if (d < best.d) best = { d, i, t: j / 100 };
    }
  }
  if (best.d <= tol) { splitSegment(best.i, best.t); return true; }

  // away from the wall: add it to the nearest stretch of wall, where you clicked
  if (y < 0) return false;
  splitSegment(best.i, best.t);
  const p = pts[best.i + 1];
  p.x = Math.max(0, x); p.y = y;
  autoHandle(pts, best.i + 1);
  return true;
}

function addPointInBiggestGap() {
  const pts = state.pts;
  if (pts.length - 2 >= MAX_WALL_POINTS) return;
  let best = 0, gap = -1;
  for (let i = 0; i < pts.length - 1; i++) { const g = Math.hypot(pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y); if (g > gap) { gap = g; best = i; } }
  splitSegment(best, 0.5);
}

function removePoint(i) {
  if (i <= 0 || i >= state.pts.length - 1) return;
  state.pts.splice(i, 1); selected = -1;
}

// ---------- formatting ----------

const fx = (v, d = 1) => (Math.round(v * 10 ** d) / 10 ** d).toFixed(d);
const vol = ml => state.volUnit === 'ml' ? `${Math.round(ml).toLocaleString()} ml` : `${fx(ml / ML_PER_FLOZ, 1)} fl oz`;
const wt = g => state.wUnit === 'g' ? `${Math.round(g).toLocaleString()} g` : `${fx(g / G_PER_LB, 2)} lbs`;

// ---------- rendering ----------

const NS = 'http://www.w3.org/2000/svg';
function el(tag, attrs = {}, text) {
  const e = document.createElementNS(NS, tag);
  for (const k in attrs) e.setAttribute(k, attrs[k]);
  if (text != null) e.textContent = text;
  return e;
}

function render() {
  const r = compute();
  const kp = kPrimary(), kg = kGhost(), kT = shrinkK();
  const w = svg.clientWidth, h = svg.clientHeight;
  if (!w || !h) { renderPanel(r); return; }
  const pts = state.pts;

  if (!dragging || !fit) {
    let R = r.maxR, Ht = r.H;
    for (const p of pts) for (const hd of [p.hin, p.hout]) { R = Math.max(R, p.x, p.x + hd.dx); Ht = Math.max(Ht, p.y + hd.dy); }
    R *= kT; Ht *= kT;
    const padX = 84, padT = 44, padB = 44;
    const s = Math.min((w - 2 * padX) / (2 * R), (h - padT - padB) / Ht);
    fit = { s, cx: w / 2, baseY: padT + Ht * s + (h - padT - padB - Ht * s) / 2 };
  }
  const { s, cx, baseY } = fit;
  const X = x => cx + x * s, Y = y => baseY - y * s;

  svg.textContent = '';
  svg.setAttribute('viewBox', `0 0 ${w} ${h}`);
  svg.classList.toggle('locked', !editing);

  // grid, 1 cm in the displayed scale
  const g = el('g');
  const cmL = Math.floor(-cx / s), cmR = Math.ceil((w - cx) / s);
  const cmB = Math.floor((baseY - h) / s), cmT = Math.ceil(baseY / s);
  for (let c = cmL; c <= cmR; c++) g.append(el('line', { x1: X(c), x2: X(c), y1: 0, y2: h, stroke: c % 5 ? 'var(--grid)' : 'var(--grid-strong)' }));
  for (let c = cmB; c <= cmT; c++) g.append(el('line', { x1: 0, x2: w, y1: Y(c), y2: Y(c), stroke: c % 5 ? 'var(--grid)' : 'var(--grid-strong)' }));
  svg.append(g);

  const P = (p, k) => `${X(p.x * k).toFixed(2)},${Y(p.y * k).toFixed(2)}`;
  const Pm = (p, k) => `${X(-p.x * k).toFixed(2)},${Y(p.y * k).toFixed(2)}`;
  const mirrored = (chain, k) => 'M' + chain.map(p => P(p, k)).join('L') + 'L' + chain.slice().reverse().map(p => Pm(p, k)).join('L') + 'Z';

  // water to the fill line
  if (r.ok && r.cavFill.length > 1 && r.fillLevel > state.floor) {
    svg.append(el('path', { d: mirrored(r.cavFill, kp), fill: 'var(--water-fill)' }));
    const top = { x: r.fillLineR, y: r.fillLevel };
    svg.append(el('line', { x1: X(-top.x * kp), x2: X(top.x * kp), y1: Y(top.y * kp), y2: Y(top.y * kp), stroke: 'var(--water)', 'stroke-width': 1.5, 'stroke-dasharray': '5 4' }));
    svg.append(label(X(-top.x * kp) + 8, Y(top.y * kp) + 15, 'fill line', 'start', 'var(--water)'));
  }

  // clay section
  if (r.ok) svg.append(el('path', { d: mirrored(r.clayChain, kp), fill: 'var(--clay-fill)', stroke: 'var(--clay)', 'stroke-width': 1.6, 'stroke-linejoin': 'round' }));
  else svg.append(el('path', { d: mirrored(r.outer, kp), fill: 'var(--clay-fill)', stroke: 'var(--warn)', 'stroke-width': 1.6 }));

  // ghost outline: left wall down, across the base, right wall up
  const gd = 'M' + r.outer.slice().reverse().map(p => Pm(p, kg)).join('L') + 'L' + r.outer.map(p => P(p, kg)).join('L');
  svg.append(el('path', { d: gd, fill: 'none', stroke: 'var(--ghost)', 'stroke-width': 1.3, 'stroke-dasharray': '6 5' }));

  // centre axis
  svg.append(el('line', { x1: cx, x2: cx, y1: Y(r.H * kT) - 24, y2: baseY + 12, stroke: 'var(--muted)', 'stroke-width': 1, 'stroke-dasharray': '10 4 2 4', opacity: .6 }));

  // dimensions in the displayed state: outside, then inside in blue
  const rim = pts[pts.length - 1], base = pts[0];
  const topY = Y(Math.max(r.H * Math.max(kp, kg), ...pts.map(p => p.y + Math.max(0, p.hin.dy)).map(v => v * kp)));
  const rimOnTop = rim.y >= r.H - 1e-6;
  if (rim.x > 0.02) hDim(X(-rim.x * kp), X(rim.x * kp), rimOnTop ? Math.min(topY, Y(r.H * kp)) - 16 : Y(rim.y * kp) - 10, `Ø ${fx(rim.x * 2 * kp)}`, r.ok && !r.closed && `in ${fx(r.inRimR * 2 * kp)}`);
  hDim(X(-base.x * kp), X(base.x * kp), baseY + 20, `Ø ${fx(base.x * 2 * kp)}`, r.ok && `floor in ${fx(r.inFloorR * 2 * kp)}`, true);
  if (r.maxR - Math.max(rim.x, base.x) > 0.02) {
    hDim(X(-r.maxR * kp), X(r.maxR * kp), Y(r.maxY * kp), `Ø ${fx(r.maxR * 2 * kp)}`, r.ok && `in ${fx(r.inMaxR * 2 * kp)}`);
  }
  vDim(X(r.maxR * kT) + 26, baseY, Y(r.H * kp), fx(r.H * kp), 'start', 'var(--ink)');
  if (r.ok) vDim(X(-r.maxR * kT) - 26, Y(state.floor * kp), Y(r.brim * kp), `depth ${fx(r.depth * kp)}`, 'end', 'var(--water)');

  // handles and anchors
  if (editing) {
    const hg = el('g');
    pts.forEach((p, i) => {
      const sel = i === selected;
      for (const side of ['hin', 'hout']) {
        if ((i === 0 && side === 'hin') || (i === pts.length - 1 && side === 'hout')) continue;
        const hd = p[side];
        if (hlen(hd) < 1e-6) continue;
        const ax = X(p.x * kp), ay = Y(p.y * kp), hx = X((p.x + hd.dx) * kp), hy = Y((p.y + hd.dy) * kp);
        hg.append(el('line', { x1: ax, y1: ay, x2: hx, y2: hy, stroke: 'var(--accent)', 'stroke-width': 1, opacity: sel ? 1 : .4 }));
        const c = el('g', { 'data-h': `${i},${side}`, style: 'cursor:grab', opacity: sel ? 1 : .55 });
        c.append(el('circle', { cx: hx, cy: hy, r: 11, fill: 'transparent' }));
        c.append(el('circle', { cx: hx, cy: hy, r: 4, fill: 'var(--panel)', stroke: 'var(--accent)', 'stroke-width': 1.5 }));
        hg.append(c);
      }
    });
    svg.append(hg);
    pts.forEach((p, i) => {
      const end = i === 0 || i === pts.length - 1, sel = i === selected;
      const ax = X(p.x * kp), ay = Y(p.y * kp), rr = sel ? 7.5 : 6;
      const c = el('g', { 'data-i': i, style: 'cursor:grab' });
      c.append(el('circle', { cx: ax, cy: ay, r: 14, fill: 'transparent' }));
      const look = { fill: end ? 'var(--panel)' : 'var(--ink)', stroke: sel ? 'var(--accent)' : 'var(--ink)', 'stroke-width': end || sel ? 2.5 : 1.5 };
      if (pointMode(i) === 'smooth') c.append(el('circle', { cx: ax, cy: ay, r: rr, ...look }));
      else c.append(el('rect', { x: ax - rr * .8, y: ay - rr * .8, width: rr * 1.6, height: rr * 1.6, transform: `rotate(45 ${ax} ${ay})`, ...look }));
      svg.append(c);
    });
  }

  function label(x, y, text, anchor = 'middle', color = 'var(--ink)') {
    return el('text', {
      x, y, 'text-anchor': anchor, fill: color, 'font-size': 12, 'font-family': 'inherit',
      'paint-order': 'stroke', stroke: 'var(--bg)', 'stroke-width': 4, 'stroke-linejoin': 'round',
      style: 'font-variant-numeric: tabular-nums',
    }, text);
  }
  function hDim(x1, x2, y, text, inText, below) {
    const d = el('g', { stroke: 'var(--muted)', 'stroke-width': 1 });
    d.append(el('line', { x1, x2, y1: y, y2: y }));
    d.append(el('line', { x1, x2: x1, y1: y - 5, y2: y + 5 }));
    d.append(el('line', { x1: x2, x2, y1: y - 5, y2: y + 5 }));
    svg.append(d);
    const t = label((x1 + x2) / 2, below ? y + 16 : y - 6, '');
    t.append(el('tspan', {}, text));
    if (inText) t.append(el('tspan', { fill: 'var(--water)', dx: 8 }, inText));
    svg.append(t);
  }
  function vDim(x, y1, y2, text, anchor, color) {
    const d = el('g', { stroke: color === 'var(--ink)' ? 'var(--muted)' : color, 'stroke-width': 1 });
    d.append(el('line', { x1: x, x2: x, y1, y2 }));
    d.append(el('line', { x1: x - 5, x2: x + 5, y1, y2: y1 }));
    d.append(el('line', { x1: x - 5, x2: x + 5, y1: y2, y2 }));
    svg.append(d);
    svg.append(label(anchor === 'start' ? x + 8 : x - 8, (y1 + y2) / 2 + 4, text, anchor, color));
  }

  renderPanel(r);
}

function renderPanel(r) {
  const kT = shrinkK(), kp = kPrimary();
  const fired = state.view === 'fired';
  const pts = state.pts, rim = pts[pts.length - 1], base = pts[0];

  $('lgPrimary').textContent = fired ? 'fired' : 'thrown';
  $('lgGhost').textContent = fired ? 'thrown' : 'fired';
  $('editingBadge').textContent = fired ? 'fired sizes' : 'thrown sizes';
  document.querySelectorAll('.seg[data-key]').forEach(sg => sg.querySelectorAll('button').forEach(b => b.classList.toggle('on', state[sg.dataset.key] === b.dataset.v)));

  const set = (id, v) => { const e = $(id); if (document.activeElement !== e) e.value = v; };
  set('name', state.name);
  set('f-h', fx(r.H * kp));
  set('f-rim', fx(rim.x * 2 * kp));
  set('f-max', fx(r.maxR * 2 * kp));
  set('f-base', fx(base.x * 2 * kp));
  set('f-depth', fx(r.depth * kp));
  set('f-rim-in', fx(r.inRimR * 2 * kp));
  set('f-max-in', fx(r.inMaxR * 2 * kp));
  set('f-floor-in', fx(r.inFloorR * 2 * kp));
  set('f-wall', fx(state.wall * 10 * kp));
  set('f-floor', fx(state.floor * 10 * kp));
  set('f-fill', fx(state.fill * kp));
  set('f-shrink', state.shrink);
  set('f-density', state.density);
  set('f-trim', state.trim);
  const preset = $('f-trim-preset');
  preset.value = [...preset.options].some(o => +o.value === state.trim && o.value !== 'custom') ? String(state.trim) : 'custom';

  const wallPts = pts.length - 2;
  $('palette').hidden = !editing;
  $('ptCount').textContent = `${wallPts} / ${MAX_WALL_POINTS} points`;
  $('addPt').disabled = wallPts >= MAX_WALL_POINTS;
  $('delPt').disabled = !(selected > 0 && selected < pts.length - 1);
  $('editToggle').textContent = editing ? 'Done editing' : 'Edit shape';

  const hasSel = editing && selected >= 0 && selected < pts.length;
  const isEnd = hasSel && (selected === 0 || selected === pts.length - 1);
  const mode = hasSel ? pointMode(selected) : null;
  $('ptInfo').textContent = '';
  if (hasSel) {
    const p = pts[selected];
    const name = selected === 0 ? 'Base' : selected === pts.length - 1 ? 'Rim' : `Point ${selected}`;
    $('ptInfo').textContent = `${name}: radius ${fx(p.x * kp)} · height ${fx(p.y * kp)} cm`;
  }
  $('ptType').querySelectorAll('button').forEach(b => {
    b.disabled = !hasSel || (isEnd && b.dataset.v === 'sharp');
    b.querySelector('span').textContent = { smooth: isEnd ? 'Curved' : 'Smooth', sharp: 'Sharp', straight: 'Straight' }[b.dataset.v];
    b.classList.toggle('on', hasSel && (isEnd ? (mode === 'straight') === (b.dataset.v === 'straight') : mode === b.dataset.v));
  });

  const k3 = kT ** 3;
  const fc = fired ? 'primary' : 'secondary', tc = fired ? 'secondary' : 'primary';
  const both = (o, i, k) => `${fx(o * k)} <span class="in">/ ${r.ok ? fx(i * k) : '–'}</span> cm`;
  const rows = [
    ['Height / depth', k => both(r.H, r.depth, k)],
    ['Rim Ø', k => both(rim.x * 2, r.inRimR * 2, k)],
    ['Widest Ø', k => both(r.maxR * 2, r.inMaxR * 2, k)],
    ['Base / floor Ø', k => both(base.x * 2, r.inFloorR * 2, k)],
    ['Wall', k => `${fx(state.wall * 10 * k)} mm`, 'sep'],
    ['Floor', k => `${fx(state.floor * 10 * k)} mm`],
    ['Capacity', k => vol(r.brimVol * k ** 3)],
  ];
  $('results').innerHTML = `
    <h2>Results</h2>
    <div class="big">
      <div><div class="label">Capacity, fired</div><div class="val">${vol(r.brimVol)}</div><div class="sub">${vol(r.fillVol)} to fill line</div></div>
      <div><div class="label">Raw clay</div><div class="val">${wt(r.clay * k3 * state.density * (1 + state.trim / 100))}</div><div class="sub">${state.trim ? `${wt(r.clay * k3 * state.density)} in the pot + ${fx(state.trim, 0)}% trimming` : `${vol(r.clay * k3)} of wet clay`}</div></div>
    </div>
    <table>
      <thead><tr><th>outside <span class="in">/ inside</span></th><th class="${fc}">Fired</th><th class="${tc}">Thrown</th></tr></thead>
      <tbody>
        ${rows.map(([n, f, cls]) => `<tr class="${cls || ''}"><td>${n}</td><td class="${fc}">${f(1)}</td><td class="${tc}">${f(kT)}</td></tr>`).join('')}
      </tbody>
    </table>
    ${r.warn.map(w => `<div class="warn">${w}</div>`).join('')}`;
}

// ---------- interaction ----------

function toModel(e) {
  const rect = svg.getBoundingClientRect(), kp = kPrimary();
  const snap = v => Math.round(v * 20) / 20; // 0.5 mm in the displayed scale
  return {
    x: snap((e.clientX - rect.left - fit.cx) / fit.s) / kp,
    y: snap((fit.baseY - (e.clientY - rect.top)) / fit.s) / kp,
  };
}

svg.addEventListener('pointerdown', e => {
  if (!editing) return;
  const hh = e.target.closest('[data-h]'), ha = e.target.closest('[data-i]');
  if (ha) { dragging = { i: +ha.dataset.i }; selected = dragging.i; }
  else if (hh) { const [i, side] = hh.dataset.h.split(','); dragging = { i: +i, side }; selected = +i; }
  else { if (selected >= 0) { selected = -1; render(); } return; }
  svg.setPointerCapture(e.pointerId);
  e.preventDefault();
  render();
});
svg.addEventListener('pointermove', e => {
  if (!dragging) return;
  const p = toModel(e);
  if (dragging.side) moveHandle(dragging.i, dragging.side, p.x, p.y, e.altKey);
  else movePoint(dragging.i, p.x, p.y);
  render();
});
const endDrag = () => { if (dragging) { dragging = null; render(); persist(); } };
svg.addEventListener('pointerup', endDrag);
svg.addEventListener('pointercancel', endDrag);
svg.addEventListener('dblclick', e => {
  if (!editing) return;
  const ha = e.target.closest('[data-i]');
  if (ha) {
    const i = +ha.dataset.i;
    if (i > 0 && i < state.pts.length - 1) setPointMode(i, pointMode(i) === 'smooth' ? 'sharp' : 'smooth');
  } else if (!e.target.closest('[data-h]')) {
    const p = toModel(e);
    addPointAt(Math.abs(p.x), p.y, 12 / (fit.s * kPrimary()));
  }
  render(); persist();
});
document.addEventListener('keydown', e => {
  if ((e.key === 'Delete' || e.key === 'Backspace') && !/INPUT|TEXTAREA/.test(document.activeElement.tagName) && selected > 0) {
    removePoint(selected); render(); persist(); e.preventDefault();
  }
});

document.querySelectorAll('.seg[data-key]').forEach(sg => sg.addEventListener('click', e => {
  const b = e.target.closest('button'); if (!b) return;
  state[sg.dataset.key] = b.dataset.v;
  if (sg.dataset.key === 'view') fit = null;
  render(); savePrefs();
}));
$('ptType').addEventListener('click', e => {
  const b = e.target.closest('button'); if (!b || selected < 0) return;
  setPointMode(selected, b.dataset.v);
  render(); persist();
});

// Inputs show the displayed state (fired or thrown); store them back as fired cm.
const bind = (id, apply) => $(id).addEventListener('input', e => {
  const v = parseFloat(e.target.value);
  if (!isFinite(v)) return;
  apply(v); fit = null; render(); persist();
});
const fromDisp = v => v / kPrimary();
bind('f-h', v => v > 0.5 && setHeight(fromDisp(v)));
bind('f-rim', v => v >= 0 && (state.pts[state.pts.length - 1].x = fromDisp(v) / 2));
bind('f-max', v => v > 0.5 && setMaxRadius(fromDisp(v) / 2));
bind('f-base', v => v > 0.5 && (state.pts[0].x = fromDisp(v) / 2));
bind('f-depth', v => v > 0.1 && setInside('depth', fromDisp(v)));
bind('f-rim-in', v => v >= 0 && setInside('rim', fromDisp(v)));
bind('f-max-in', v => v > 0.1 && setInside('max', fromDisp(v)));
bind('f-floor-in', v => v > 0.1 && setInside('floor', fromDisp(v)));
bind('f-wall', v => v > 0 && (state.wall = fromDisp(v) / 10));
bind('f-floor', v => v > 0 && (state.floor = fromDisp(v) / 10));
bind('f-fill', v => v >= 0 && (state.fill = fromDisp(v)));
bind('f-shrink', v => v >= 0 && v < 50 && (state.shrink = v));
bind('f-density', v => v > 0 && (state.density = v));
bind('f-trim', v => v >= 0 && (state.trim = v));
$('f-trim-preset').addEventListener('change', e => {
  if (e.target.value === 'custom') { $('f-trim').focus(); return; }
  state.trim = +e.target.value; render(); persist();
});
document.querySelectorAll('input[type=number]').forEach(i => i.addEventListener('blur', render));
$('name').addEventListener('input', e => { state.name = e.target.value; persist(); });

$('addPt').addEventListener('click', () => { addPointInBiggestGap(); render(); persist(); });
$('delPt').addEventListener('click', () => { removePoint(selected); render(); persist(); });
$('editToggle').addEventListener('click', () => { editing = !editing; if (!editing) selected = -1; render(); });

new ResizeObserver(() => { fit = null; render(); }).observe(svg);
matchMedia('(max-width: 800px)').addEventListener('change', () => { editing = !isMobile(); render(); });

return {
  // Show a design. Keeps the selection only when reloading the same design after a sync.
  load(design, { keepSelection = false } = {}) {
    const s = sanitize(design);
    if (!s) return false;
    if (dragging) return false; // never yank a point out from under a drag
    state = { ...s, view: state.view, volUnit: state.volUnit, wUnit: state.wUnit };
    if (!keepSelection || selected >= state.pts.length) selected = -1;
    fit = null; render();
    return true;
  },
  isBusy: () => !!dragging,
  design: () => clone(state),
  compute,
};
}
