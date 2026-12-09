// The profile editor: canvas, form fields and results panel for one design.
// Adapted from the original single-file Pottery Planner. A design is a list of layers,
// each a pot of its own drawn in the same view. The editor works on `state`, the selected
// layer of `doc` (fired cm); `prefs` are this device's display preferences.
import {
  MAX_WALL_POINTS, MAX_TRIM_POINTS, MAX_LAYERS, ML_PER_FLOZ, G_PER_LB, DEFAULT_DESIGN, clone, sanitize, compute as computeDesign,
  hlen, autoHandle, segCtrl, bez, sampleOuter, maxRadius, scaleX, rawClay,
  hasTrimOutline, attachTrim, defaultTrimOutline, nearestOnProfile, layerName, newLayer,
} from './geometry.js';

import { layerColor } from './colors.js';

const PREFS_KEY = 'pottery-prefs-v1';
const PREF_DEFAULTS = { view: 'fired', volUnit: 'ml', wUnit: 'g' };

export function createEditor({ onChange }) {
let doc = sanitize(DEFAULT_DESIGN), active = 0;
let state = doc.layers[0];
const prefs = loadPrefs();
let renamingLayer = -1;
// selected is an index into state[selLine]: 'pts' (the wall) or 'trimPts' (the trim outline)
let dragging = null, selected = -1, selLine = 'pts', fit = null;
let editing = !isMobile();

const $ = id => document.getElementById(id);
const svg = $('canvas');

function isMobile() { return matchMedia('(max-width: 800px)').matches; }
function loadPrefs() {
  try { return { ...PREF_DEFAULTS, ...JSON.parse(localStorage.getItem(PREFS_KEY) || '{}') }; }
  catch { return { ...PREF_DEFAULTS }; }
}
function savePrefs() {
  const { view, volUnit, wUnit } = prefs;
  try { localStorage.setItem(PREFS_KEY, JSON.stringify({ view, volUnit, wUnit })); } catch {}
}
// Called after every edit; the library stores the design and schedules a sync.
function persist() {
  attachTrim(state);
  onChange(clone(doc));
}

// ---------- layers ----------

// Results for layers other than the selected one, kept until the layer changes.
const layerCache = new WeakMap();
function computeLayer(l) {
  const key = JSON.stringify(l), c = layerCache.get(l);
  if (c && c.key === key) return c.r;
  const r = computeDesign(l);
  layerCache.set(l, { key, r });
  return r;
}
function setActive(i) {
  if (i < 0 || i >= doc.layers.length || i === active) return;
  active = i; state = doc.layers[i]; select('pts', -1);
}
function addLayer() {
  if (doc.layers.length >= MAX_LAYERS) return;
  doc.layers.push(newLayer(state));
  setActive(doc.layers.length - 1);
}
function removeLayer(i) {
  if (doc.layers.length <= 1) return;
  doc.layers.splice(i, 1);
  active = Math.min(i <= active ? Math.max(0, active - 1) : active, doc.layers.length - 1);
  state = doc.layers[active]; select('pts', -1);
}
// Hidden layers aren't drawn unless selected. Hiding the selected one moves to the next shown.
function toggleHidden(i) {
  const l = doc.layers[i];
  if (l.hidden) { delete l.hidden; return; }
  l.hidden = true;
  if (i === active) {
    const next = doc.layers.findIndex((x, j) => j !== i && !x.hidden);
    if (next >= 0) setActive(next);
  }
}
function setLift(v) {
  // any height, below the other layers too: the drawing fits whatever is lowest
  const l = Math.round(v * 200) / 200;
  if (l) state.lift = l; else delete state.lift;
}
// Upside down: the layer is drawn turned over within its own height, rim on the base line.
function toggleUpsideDown(i) {
  const l = doc.layers[i];
  if (l.upsideDown) delete l.upsideDown; else l.upsideDown = true;
}
// The trim outline is the clay as thrown, so it's only drawn and edited in the Thrown view.
const showTrim = () => prefs.view === 'thrown' && hasTrimOutline(state);
const line = (which = selLine) => (which === 'trimPts' ? (showTrim() ? state.trimPts : []) : state.pts);
const maxPoints = which => which === 'trimPts' ? MAX_TRIM_POINTS : MAX_WALL_POINTS + 2;
function select(which, i) { selLine = which; selected = i; }
const compute = (s = state) => computeDesign(s);

// ---------- shape edits (fired cm) ----------

const shrinkK = () => 1 / (1 - Math.min(state.shrink, 60) / 100);
const kPrimary = () => prefs.view === 'fired' ? 1 : shrinkK();
const kGhost = () => prefs.view === 'fired' ? shrinkK() : 1;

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

function movePoint(which, i, x, y) {
  const pts = line(which), p = pts[i];
  if (which === 'trimPts') {
    // The trim outline starts on the base line outside the base corner and ends on the wall.
    if (i === 0) { p.x = Math.max(state.pts[0].x, x); p.y = 0; }
    else if (i === pts.length - 1) { const q = nearestOnProfile(sampleOuter(state.pts), { x, y }); p.x = q.x; p.y = q.y; }
    else { p.x = Math.max(0, x); p.y = Math.max(0, y); }
    return;
  }
  // Points go anywhere above the base line; the rim may reach the axis to close the form.
  // Only the base corner stays on the ground and away from the axis.
  if (i === 0) { p.x = Math.max(0.3, x); p.y = 0; }
  else { p.x = Math.max(0, x); p.y = Math.max(0, y); }
}

function moveHandle(which, i, side, x, y, breakSmooth) {
  const pts = line(which), p = pts[i];
  p[side] = { dx: x - p.x, dy: y - p.y };
  if (breakSmooth) { p.type = 'sharp'; return; }
  const other = side === 'hout' ? 'hin' : 'hout';
  const isEnd = i === 0 || i === pts.length - 1;
  if (p.type === 'smooth' && !isEnd) {
    const L = hlen(p[side]) || 1, Lo = hlen(p[other]) || L;
    p[other] = { dx: -p[side].dx / L * Lo, dy: -p[side].dy / L * Lo };
  }
}

function pointMode(i, which = selLine) {
  const p = line(which)[i];
  return hlen(p.hin) < 1e-6 && hlen(p.hout) < 1e-6 ? 'straight' : p.type;
}
function setPointMode(i, mode, which = selLine) {
  const pts = line(which), p = pts[i];
  if (!p) return;
  const isEnd = i === 0 || i === pts.length - 1;
  if (mode === 'straight') { p.type = 'sharp'; p.hin = { dx: 0, dy: 0 }; p.hout = { dx: 0, dy: 0 }; return; }
  if (pointMode(i, which) === 'straight') autoHandle(pts, i);
  p.type = isEnd ? 'smooth' : mode;
  if (mode === 'smooth' && !isEnd) {
    // line the handles up along their average direction, keeping each one's length
    const li = hlen(p.hin), lo = hlen(p.hout);
    if (li < 1e-6 || lo < 1e-6) { autoHandle(pts, i); return; }
    let dx = p.hout.dx / lo - p.hin.dx / li, dy = p.hout.dy / lo - p.hin.dy / li;
    const L = Math.hypot(dx, dy) || 1; dx /= L; dy /= L;
    p.hout = { dx: dx * lo, dy: dy * lo }; p.hin = { dx: -dx * li, dy: -dy * li };
  }
}

// Split segment i at t without changing the curve's shape (de Casteljau).
function splitSegment(i, t, which = 'pts') {
  const pts = line(which), c = segCtrl(pts, i);
  const L = (a, b) => ({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });
  const p01 = L(c[0], c[1]), p12 = L(c[1], c[2]), p23 = L(c[2], c[3]);
  const p012 = L(p01, p12), p123 = L(p12, p23), m = L(p012, p123);
  const a = pts[i], b = pts[i + 1];
  a.hout = { dx: p01.x - a.x, dy: p01.y - a.y };
  b.hin = { dx: p23.x - b.x, dy: p23.y - b.y };
  pts.splice(i + 1, 0, {
    x: Math.max(which === 'pts' ? 0.3 : 0, m.x), y: m.y, type: 'smooth',
    hin: { dx: p012.x - m.x, dy: p012.y - m.y }, hout: { dx: p123.x - m.x, dy: p123.y - m.y },
  });
  select(which, i + 1);
}

function nearestOnCurve(pts, x, y) {
  let best = { d: Infinity };
  for (let i = 0; i < pts.length - 1; i++) {
    const c = segCtrl(pts, i);
    for (let j = 1; j < 100; j++) {
      const q = bez(c, j / 100), d = Math.hypot(q.x - x, q.y - y);
      if (d < best.d) best = { d, i, t: j / 100 };
    }
  }
  return best;
}

function addPointAt(x, y, tol) {
  const pts = state.pts;
  // on the trim outline, if that's where you clicked
  if (showTrim() && state.trimPts.length < MAX_TRIM_POINTS) {
    const bt = nearestOnCurve(state.trimPts, x, y);
    if (bt.d <= tol && bt.d <= nearestOnCurve(pts, x, y).d) { splitSegment(bt.i, bt.t, 'trimPts'); return true; }
  }
  if (pts.length - 2 >= MAX_WALL_POINTS) return false;
  const best = nearestOnCurve(pts, x, y);
  if (best.d <= tol) { splitSegment(best.i, best.t); return true; }

  // away from the wall: add it to the nearest stretch of wall, where you clicked
  if (y < 0) return false;
  splitSegment(best.i, best.t);
  const p = pts[best.i + 1];
  p.x = Math.max(0, x); p.y = y;
  autoHandle(pts, best.i + 1);
  return true;
}

function addPointInBiggestGap(which = selLine) {
  const pts = line(which);
  if (pts.length >= maxPoints(which)) return;
  let best = 0, gap = -1;
  for (let i = 0; i < pts.length - 1; i++) { const g = Math.hypot(pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y); if (g > gap) { gap = g; best = i; } }
  splitSegment(best, 0.5, which);
}

function removePoint(i, which = selLine) {
  const pts = line(which);
  if (i <= 0 || i >= pts.length - 1) return;
  pts.splice(i, 1); select('pts', -1);
}

function toggleTrimOutline() {
  // In the Fired view, Trim first switches to Thrown, where the outline is drawn.
  if (prefs.view !== 'thrown') { prefs.view = 'thrown'; savePrefs(); if (hasTrimOutline(state)) return; }
  // Switching off keeps the outline, so switching on again brings back the one you drew.
  else if (hasTrimOutline(state)) { state.trimOff = true; select('pts', -1); return; }
  delete state.trimOff;
  if (!(state.trimPts?.length >= 2)) state.trimPts = defaultTrimOutline(state);
  attachTrim(state); select('trimPts', 1);
}

// ---------- formatting ----------

const fx = (v, d = 1) => (Math.round(v * 10 ** d) / 10 ** d).toFixed(d);
const vol = ml => prefs.volUnit === 'ml' ? `${Math.round(ml).toLocaleString()} ml` : `${fx(ml / ML_PER_FLOZ, 1)} fl oz`;
const wt = g => prefs.wUnit === 'g' ? `${Math.round(g).toLocaleString()} g` : `${fx(g / G_PER_LB, 2)} lbs`;

// ---------- rendering ----------

const NS = 'http://www.w3.org/2000/svg';
function el(tag, attrs = {}, text) {
  const e = document.createElementNS(NS, tag);
  for (const k in attrs) e.setAttribute(k, attrs[k]);
  if (text != null) e.textContent = text;
  return e;
}

function render() {
  attachTrim(state);
  const r = compute();
  const kp = kPrimary(), kg = kGhost(), kT = shrinkK();
  const w = svg.clientWidth, h = svg.clientHeight;
  if (!w || !h) { renderPanel(r); return; }
  const pts = state.pts;

  // the other layers that are shown, drawn behind the selected one
  const others = doc.layers.map((l, i) => (i === active || l.hidden ? null : { i, l, r: computeLayer(l) })).filter(Boolean);

  if (!dragging || !fit) {
    // every shown layer counts the same: from the lowest base to the highest top
    let R = r.maxR, Ht = r.H;
    for (const p of [...pts, ...line('trimPts')]) for (const hd of [p.hin, p.hout]) { R = Math.max(R, p.x, p.x + hd.dx); Ht = Math.max(Ht, p.y + hd.dy); }
    let lo = state.lift || 0;
    Ht += lo;
    for (const o of others) { const ol = o.l.lift || 0; R = Math.max(R, o.r.maxR); Ht = Math.max(Ht, ol + o.r.H); lo = Math.min(lo, ol); }
    R *= kT; Ht *= kT; lo *= kT;
    const padX = 84, padT = 44, padB = 44;
    const s = Math.min((w - 2 * padX) / (2 * R), (h - padT - padB) / Math.max(Ht - lo, 0.1));
    // flipH: the height an upside-down layer turns over in, held still while dragging
    fit = { s, cx: w / 2, baseY: padT + Ht * s + (h - padT - padB - (Ht - lo) * s) / 2, flipH: r.H, lo };
  }
  const { s, cx, baseY } = fit;
  const X = x => cx + x * s, Y = y => baseY - y * s;
  // Heights of the selected layer: model y (fired cm) shown at scale k, turned over if upside down.
  // lift: how far the layer stands above the base line (fired cm), so a lid can sit on its pot
  const flip = !!state.upsideDown, fH = fit.flipH, lift = state.lift || 0;
  // (the lift is in the shown state, so the other state's outline stays on the layer's own base)
  const YY = (y, k = kp) => baseY - (lift * kp + (flip ? fH - y : y) * k) * s;

  svg.textContent = '';
  svg.setAttribute('viewBox', `0 0 ${w} ${h}`);
  // angled lines for the clay that's trimmed away
  const defs = el('defs'), pat = el('pattern', { id: 'trimHatch', width: 7, height: 7, patternUnits: 'userSpaceOnUse', patternTransform: 'rotate(45)' });
  pat.append(el('line', { x1: 0, y1: 0, x2: 0, y2: 7, stroke: 'var(--ghost)', 'stroke-width': 1.2 }));
  defs.append(pat); svg.append(defs);
  // A section: filled, outlined only where it meets the outside. A profile that folds back
  // (a rim turned in for a lid gallery) has wall bands that overlap; their inner edges would
  // otherwise draw lines across the clay.
  let maskN = 0;
  const section = (d, fillAttrs, stroke, width, extra = {}) => {
    const id = `sec${maskN++}`, m = el('mask', { id, maskUnits: 'userSpaceOnUse', x: 0, y: 0, width: w, height: h });
    m.append(el('rect', { x: 0, y: 0, width: w, height: h, fill: '#fff' }), el('path', { d, fill: '#000' }));
    defs.append(m);
    const g = el('g', extra);
    g.append(el('path', { d, ...fillAttrs }));
    g.append(el('path', { d, fill: 'none', stroke, 'stroke-width': width * 2, 'stroke-linejoin': 'round', mask: `url(#${id})` }));
    return g;
  };
  svg.classList.toggle('locked', !editing);
  // the selected layer is drawn in its own colour
  const ac = layerColor(active);
  svg.style.cssText = active ? `--clay: ${ac}; --clay-fill: color-mix(in srgb, ${ac} 34%, var(--bg)); --accent: ${ac};` : '';

  // grid, 1 cm in the displayed scale
  const g = el('g');
  const cmL = Math.floor(-cx / s), cmR = Math.ceil((w - cx) / s);
  const cmB = Math.floor((baseY - h) / s), cmT = Math.ceil(baseY / s);
  for (let c = cmL; c <= cmR; c++) g.append(el('line', { x1: X(c), x2: X(c), y1: 0, y2: h, stroke: c % 5 ? 'var(--grid)' : 'var(--grid-strong)' }));
  for (let c = cmB; c <= cmT; c++) g.append(el('line', { x1: 0, x2: w, y1: Y(c), y2: Y(c), stroke: c % 5 ? 'var(--grid)' : 'var(--grid-strong)' }));
  svg.append(g);

  const P = (p, k, yf = YY) => `${X(p.x * k).toFixed(2)},${yf(p.y, k).toFixed(2)}`;
  const Pm = (p, k, yf = YY) => `${X(-p.x * k).toFixed(2)},${yf(p.y, k).toFixed(2)}`;
  const mirrored = (chain, k, yf) => 'M' + chain.map(p => P(p, k, yf)).join('L') + 'L' + chain.slice().reverse().map(p => Pm(p, k, yf)).join('L') + 'Z';

  // water to the fill line, under the other layers so they show through it
  // (not drawn upside down, where it would hang from the floor; the capacity stays the same)
  if (r.ok && !flip && r.cavFill.length > 1 && r.fillLevel > state.floor) {
    svg.append(el('path', { d: mirrored(r.cavFill, kp), fill: 'var(--water-fill)' }));
    const top = { x: r.fillLineR, y: r.fillLevel };
    svg.append(el('line', { x1: X(-top.x * kp), x2: X(top.x * kp), y1: Y(top.y * kp), y2: Y(top.y * kp), stroke: 'var(--water)', 'stroke-width': 1.5, 'stroke-dasharray': '5 4' }));
    svg.append(label(X(-top.x * kp) + 8, Y(top.y * kp) + 15, 'fill line', 'start', 'var(--water)'));
  }

  // other layers: a light section in their colour, named at the rim; click one to select it
  for (const o of others) {
    const col = layerColor(o.i), chain = o.r.ok ? o.r.clayChain : o.r.outer;
    const oY = (y, k) => baseY - ((o.l.lift || 0) + (o.l.upsideDown ? o.r.H - y : y)) * k * s;
    const g2 = el('g', { 'data-layer': o.i, style: 'cursor:pointer' });
    g2.append(section(mirrored(chain, kp, oY), { fill: col, 'fill-opacity': .13 }, col, 1.5, { opacity: .85 }));
    const rim = o.l.pts[o.l.pts.length - 1];
    g2.append(label(X(Math.max(rim.x, 0.3) * kp) + 6, oY(rim.y, kp) - 6, layerName(o.l, o.i), 'start', col));
    svg.append(g2);
  }

  // clay section
  if (r.ok) svg.append(section(mirrored(r.clayChain, kp), { fill: 'var(--clay-fill)' }, 'var(--clay)', 1.6));
  else svg.append(section(mirrored(r.outer, kp), { fill: 'var(--clay-fill)' }, 'var(--warn)', 1.6));

  // trim outline (Thrown view only): the clay before trimming, as a grey dashed line like the
  // other state's outline, hatched where it's trimmed away
  if (r.trimLoop && showTrim()) {
    const loop = (k, sgn) => 'M' + r.trimLoop.map(p => `${X(sgn * p.x * k).toFixed(2)},${YY(p.y, k).toFixed(2)}`).join('L') + 'Z';
    const tp = sampleOuter(state.trimPts, 24);
    const tline = sgn => 'M' + tp.map(p => `${X(sgn * p.x * kp).toFixed(2)},${YY(p.y).toFixed(2)}`).join('L');
    for (const sgn of [1, -1]) {
      svg.append(el('path', { d: loop(kp, sgn), fill: 'url(#trimHatch)', opacity: .75 }));
      svg.append(el('path', { d: tline(sgn), fill: 'none', stroke: 'var(--ghost)', 'stroke-width': 1.3, 'stroke-dasharray': '6 5' }));
    }
    const wide = tp.reduce((m, p) => (p.x > m.x ? p : m), tp[0]);
    svg.append(label(X(wide.x * kp) + 10, YY(wide.y) + 4, 'trimmed away', 'start', 'var(--ghost)'));
  }

  // ghost outline: left wall down, across the base, right wall up
  const gd = 'M' + r.outer.slice().reverse().map(p => Pm(p, kg)).join('L') + 'L' + r.outer.map(p => P(p, kg)).join('L');
  svg.append(el('path', { d: gd, fill: 'none', stroke: 'var(--ghost)', 'stroke-width': 1.3, 'stroke-dasharray': '6 5' }));

  // centre axis
  svg.append(el('line', { x1: cx, x2: cx, y1: Y((lift + Math.max(r.H, fH)) * kT) - 24, y2: Y(Math.min(0, lift, fit.lo / kT) * kT) + 12, stroke: 'var(--muted)', 'stroke-width': 1, 'stroke-dasharray': '10 4 2 4', opacity: .6 }));

  // dimensions in the displayed state: outside, then inside in blue
  const rim = pts[pts.length - 1], base = pts[0];
  const rimOnTop = rim.y >= r.H - 1e-6;
  const rimIn = r.ok && !r.closed && `in ${fx(r.inRimR * 2 * kp)}`, floorIn = r.ok && `floor in ${fx(r.inFloorR * 2 * kp)}`;
  if (!flip) {
    const topY = Math.min(YY(r.H), YY(r.H, kg), ...pts.map(p => YY(p.y + Math.max(0, p.hin.dy))));
    if (rim.x > 0.02) hDim(X(-rim.x * kp), X(rim.x * kp), rimOnTop ? topY - 16 : YY(rim.y) - 10, `Ø ${fx(rim.x * 2 * kp)}`, rimIn);
    hDim(X(-base.x * kp), X(base.x * kp), YY(0) + 20, `Ø ${fx(base.x * 2 * kp)}`, floorIn, true);
  } else {
    // upside down: the rim is at the bottom and the base on top
    if (rim.x > 0.02) hDim(X(-rim.x * kp), X(rim.x * kp), rimOnTop ? Math.max(YY(rim.y), YY(rim.y, kg)) + 20 : YY(rim.y) + 20, `Ø ${fx(rim.x * 2 * kp)}`, rimIn, true);
    hDim(X(-base.x * kp), X(base.x * kp), Math.min(YY(0), YY(0, kg)) - 16, `Ø ${fx(base.x * 2 * kp)}`, floorIn);
  }
  if (r.maxR - Math.max(rim.x, base.x) > 0.02) {
    hDim(X(-r.maxR * kp), X(r.maxR * kp), YY(r.maxY), `Ø ${fx(r.maxR * 2 * kp)}`, r.ok && `in ${fx(r.inMaxR * 2 * kp)}`);
  }
  vDim(X(r.maxR * kT) + 26, YY(0), YY(r.H), fx(r.H * kp), 'start', 'var(--ink)');
  if (r.ok) vDim(X(-r.maxR * kT) - 26, YY(state.floor), YY(r.brim), `depth ${fx(r.depth * kp)}`, 'end', 'var(--water)');

  // handles and anchors
  if (editing) {
    for (const which of ['trimPts', 'pts']) {
      const lp = line(which), trim = which === 'trimPts';
      const ink = trim ? 'var(--ghost)' : 'var(--ink)';
      const hg = el('g');
      lp.forEach((p, i) => {
        const sel = which === selLine && i === selected;
        for (const side of ['hin', 'hout']) {
          if ((i === 0 && side === 'hin') || (i === lp.length - 1 && side === 'hout')) continue;
          const hd = p[side];
          if (hlen(hd) < 1e-6) continue;
          const ax = X(p.x * kp), ay = YY(p.y), hx = X((p.x + hd.dx) * kp), hy = YY(p.y + hd.dy);
          hg.append(el('line', { x1: ax, y1: ay, x2: hx, y2: hy, stroke: 'var(--accent)', 'stroke-width': 1, opacity: sel ? 1 : .4 }));
          const c = el('g', { 'data-h': `${which},${i},${side}`, style: 'cursor:grab', opacity: sel ? 1 : .55 });
          c.append(el('circle', { cx: hx, cy: hy, r: 11, fill: 'transparent' }));
          c.append(el('circle', { cx: hx, cy: hy, r: 4, fill: 'var(--panel)', stroke: 'var(--accent)', 'stroke-width': 1.5 }));
          hg.append(c);
        }
      });
      svg.append(hg);
      lp.forEach((p, i) => {
        const end = i === 0 || i === lp.length - 1, sel = which === selLine && i === selected;
        const ax = X(p.x * kp), ay = YY(p.y), rr = (sel ? 7.5 : 6) * (trim ? .85 : 1);
        const c = el('g', { 'data-i': `${which},${i}`, style: 'cursor:grab' });
        c.append(el('circle', { cx: ax, cy: ay, r: 14, fill: 'transparent' }));
        const look = { fill: end ? 'var(--panel)' : ink, stroke: sel ? 'var(--accent)' : ink, 'stroke-width': end || sel ? 2.5 : 1.5 };
        if (pointMode(i, which) === 'smooth') c.append(el('circle', { cx: ax, cy: ay, r: rr, ...look }));
        else c.append(el('rect', { x: ax - rr * .8, y: ay - rr * .8, width: rr * 1.6, height: rr * 1.6, transform: `rotate(45 ${ax} ${ay})`, ...look }));
        svg.append(c);
      });
    }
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
  const fired = prefs.view === 'fired';
  const pts = state.pts, rim = pts[pts.length - 1], base = pts[0];

  $('lgPrimary').textContent = fired ? 'fired' : 'thrown';
  $('lgGhost').textContent = fired ? 'thrown' : 'fired';
  $('editingBadge').textContent = fired ? 'fired sizes' : 'thrown sizes';
  document.querySelectorAll('.seg[data-key]').forEach(sg => sg.querySelectorAll('button').forEach(b => b.classList.toggle('on', prefs[sg.dataset.key] === b.dataset.v)));

  const set = (id, v) => { const e = $(id); if (document.activeElement !== e) e.value = v; };
  set('name', doc.name);
  renderLayers(r);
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
  const clay = rawClay(state, r);
  const outlined = clay.fromOutline;
  preset.disabled = outlined; $('f-trim').disabled = outlined;
  $('trimNote').hidden = !outlined;
  $('trimNote').innerHTML = outlined
    ? `<b>${wt(clay.trimmed)} trimmed away</b>, measured from the trim outline you drew, so the percentage is switched off. <button class="link" id="trimRemove">Switch the outline off</button> to use a percentage again; it’s kept for when you switch it back on.`
    : '';

  const trimSel = selLine === 'trimPts' && showTrim();
  const lp = trimSel ? state.trimPts : pts;
  const count = trimSel ? lp.length : lp.length - 2, max = trimSel ? MAX_TRIM_POINTS : MAX_WALL_POINTS;
  $('palette').hidden = !editing;
  $('ptCount').textContent = `${trimSel ? 'trim ' : ''}${count} / ${max} points`;
  $('addPt').disabled = lp.length >= maxPoints(trimSel ? 'trimPts' : 'pts');
  $('delPt').disabled = !(selected > 0 && selected < lp.length - 1);
  $('trimTool').classList.toggle('on', showTrim());
  $('trimTool').title = fired
    ? 'Trim outline: switches to the Thrown view, where it’s drawn'
    : hasTrimOutline(state) ? 'Switch the trim outline off (it’s kept for next time)' : 'Draw a trim outline: the clay as thrown, before trimming';
  $('editToggle').textContent = editing ? 'Done editing' : 'Edit shape';

  const hasSel = editing && selected >= 0 && selected < lp.length;
  const isEnd = hasSel && (selected === 0 || selected === lp.length - 1);
  const mode = hasSel ? pointMode(selected) : null;
  $('ptInfo').textContent = '';
  if (hasSel) {
    const p = lp[selected];
    const name = trimSel
      ? (selected === 0 ? 'Trim outline start' : selected === lp.length - 1 ? 'Trim outline meets the wall' : `Trim point ${selected}`)
      : (selected === 0 ? 'Base' : selected === lp.length - 1 ? 'Rim' : `Point ${selected}`);
    const above = (state.lift || 0) + (state.upsideDown ? fit.flipH - p.y : p.y);
    $('ptInfo').textContent = `${name}: radius ${fx(p.x * kp)} · height ${fx(above * kp)} cm`;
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
    <h2>Results${doc.layers.length > 1 ? `<span class="badge layer-badge"><i style="background:${layerColor(active)}"></i>${esc(layerName(state, active))}</span>` : ''}</h2>
    <div class="big">
      <div><div class="label">Capacity, fired</div><div class="val">${vol(r.brimVol)}</div><div class="sub">${vol(r.fillVol)} to fill line</div></div>
      <div><div class="label">Raw clay</div><div class="val">${wt(clay.total)}</div><div class="sub">${clay.fromOutline ? `${wt(clay.inPot)} in the pot + ${wt(clay.trimmed)} trimmed away` : state.trim ? `${wt(clay.inPot)} in the pot + ${fx(state.trim, 0)}% trimming` : `${vol(r.clay * k3)} of wet clay`}</div></div>
    </div>
    <table>
      <thead><tr><th>outside <span class="in">/ inside</span></th><th class="${fc}">Fired</th><th class="${tc}">Thrown</th></tr></thead>
      <tbody>
        ${rows.map(([n, f, cls]) => `<tr class="${cls || ''}"><td>${n}</td><td class="${fc}">${f(1)}</td><td class="${tc}">${f(kT)}</td></tr>`).join('')}
      </tbody>
    </table>
    ${r.warn.map(w => `<div class="warn">${w}</div>`).join('')}`;
}

const esc = t => String(t).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const ICON_EYE = '<svg viewBox="0 0 24 24"><path d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12z"/><circle cx="12" cy="12" r="3"/></svg>';
const ICON_EYE_OFF = '<svg viewBox="0 0 24 24"><path d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12z"/><path d="M4 4l16 16"/></svg>';
const ICON_PEN = '<svg viewBox="0 0 24 24"><path d="M4 20l1-4L16 5l3 3L8 19z"/></svg>';
// a pot standing on the line: open at the top, or turned over onto its rim
const ICON_UPRIGHT = '<svg viewBox="0 0 24 24"><path d="M6 5c0 7 1.5 11 6 11s6-4 6-11"/><path d="M3.5 20h17"/></svg>';
const ICON_UPSIDE_DOWN = '<svg viewBox="0 0 24 24"><path d="M6 17c0-7 1.5-11 6-11s6 4 6 11"/><path d="M3.5 20h17"/></svg>';
const ICON_X = '<svg viewBox="0 0 24 24"><path d="M6 6l12 12M18 6L6 18"/></svg>';

// The layers card: every layer with its own capacity and clay, and the clay for all of them.
function renderLayers(r) {
  if (renamingLayer >= 0 && $('layerList').querySelector('[data-layer-name]')) return; // don't rebuild under the cursor
  const many = doc.layers.length > 1;
  let clayAll = 0, volAll = 0;
  $('layerList').innerHTML = doc.layers.map((l, i) => {
    const lr = i === active ? r : computeLayer(l), c = rawClay(l, lr);
    clayAll += c.total; if (!l.upsideDown) volAll += lr.brimVol; // a lid adds no capacity
    const nm = renamingLayer === i
      ? `<input class="layer-rename" data-layer-name="${i}" value="${esc(l.name || '')}" placeholder="${esc(layerName(l, i))}" aria-label="Layer name">`
      : `<span class="lname">${esc(layerName(l, i))}</span>`;
    return `<li class="layer${i === active ? ' on' : ''}${l.hidden ? ' off' : ''}">
      <button class="layer-pick" data-pick="${i}" aria-pressed="${i === active}"><i class="sw" style="background:${layerColor(i)}"></i>${nm}<span class="lmeta">${vol(lr.brimVol)} · ${wt(c.total)}</span></button>
      <button class="icon-btn sm" data-eye="${i}" title="${l.hidden ? 'Show this layer' : 'Hide this layer'}" aria-label="${l.hidden ? 'Show' : 'Hide'} ${esc(layerName(l, i))}">${l.hidden ? ICON_EYE_OFF : ICON_EYE}</button>
      <button class="icon-btn sm${l.upsideDown ? ' on' : ''}" data-flip="${i}" aria-pressed="${!!l.upsideDown}" title="${l.upsideDown ? 'Upside down, as thrown. Turn right side up' : 'Right side up. Turn upside down, for forms thrown upside down'}" aria-label="${esc(layerName(l, i))} upside down">${l.upsideDown ? ICON_UPSIDE_DOWN : ICON_UPRIGHT}</button>
      <button class="icon-btn sm" data-ren="${i}" title="Rename" aria-label="Rename ${esc(layerName(l, i))}">${ICON_PEN}</button>
      ${many ? `<button class="icon-btn sm" data-del="${i}" title="Delete this layer" aria-label="Delete ${esc(layerName(l, i))}">${ICON_X}</button>` : ''}
    </li>`;
  }).join('');
  $('addLayer').disabled = doc.layers.length >= MAX_LAYERS;
  $('layersTotal').hidden = !many;
  $('layersTotal').innerHTML = many ? `All ${doc.layers.length} layers: <b>${wt(clayAll)}</b> raw clay · ${vol(volAll)} capacity` : '';
  const inp = $('layerList').querySelector('[data-layer-name]');
  if (inp) { inp.focus(); inp.select(); }
}
function finishLayerRename(inp, save) {
  const i = +inp.dataset.layerName;
  renamingLayer = -1;
  if (save && doc.layers[i]) { doc.layers[i].name = inp.value.trim(); persist(); }
  render();
}
$('layerList').addEventListener('click', e => {
  const b = e.target.closest('button');
  if (!b || e.target.closest('[data-layer-name]')) return;
  if (b.dataset.pick != null) { setActive(+b.dataset.pick); fit = null; render(); }
  else if (b.dataset.eye != null) { toggleHidden(+b.dataset.eye); fit = null; render(); persist(); }
  else if (b.dataset.flip != null) { toggleUpsideDown(+b.dataset.flip); fit = null; render(); persist(); }
  else if (b.dataset.ren != null) { renamingLayer = +b.dataset.ren; render(); }
  else if (b.dataset.del != null) {
    const i = +b.dataset.del, dlg = $('confirmDlg');
    $('confirmTitle').textContent = `Delete “${layerName(doc.layers[i], i)}”?`;
    $('confirmText').textContent = 'The other layers stay. This can’t be undone.';
    dlg.returnValue = '';
    dlg.onclose = () => { if (dlg.returnValue === 'ok') { removeLayer(i); fit = null; render(); persist(); } };
    dlg.showModal();
  }
});
$('layerList').addEventListener('keydown', e => {
  const inp = e.target.closest('[data-layer-name]');
  if (!inp) return;
  if (e.key === 'Enter') finishLayerRename(inp, true);
  if (e.key === 'Escape') { e.stopPropagation(); finishLayerRename(inp, false); }
});
$('layerList').addEventListener('focusout', e => { const inp = e.target.closest('[data-layer-name]'); if (inp && renamingLayer >= 0) finishLayerRename(inp, true); });
$('addLayer').addEventListener('click', () => { addLayer(); fit = null; render(); persist(); });

// ---------- interaction ----------

function toModel(e) {
  const rect = svg.getBoundingClientRect(), kp = kPrimary();
  const snap = v => Math.round(v * 20) / 20; // 0.5 mm in the displayed scale
  // v: height above the base line; y: height in the layer's own profile
  const v = snap((fit.baseY - (e.clientY - rect.top)) / fit.s) / kp, h = v - (state.lift || 0);
  return { x: snap((e.clientX - rect.left - fit.cx) / fit.s) / kp, y: state.upsideDown ? fit.flipH - h : h, v };
}

svg.addEventListener('pointerdown', e => {
  const lh = e.target.closest('[data-layer]');
  if (lh && !e.target.closest('[data-i],[data-h]')) { setActive(+lh.dataset.layer); fit = null; render(); return; }
  if (!editing) return;
  const hh = e.target.closest('[data-h]'), ha = e.target.closest('[data-i]');
  if (ha) { const [which, i] = ha.dataset.i.split(','); dragging = { which, i: +i }; select(which, +i); }
  else if (hh) { const [which, i, side] = hh.dataset.h.split(','); dragging = { which, i: +i, side }; select(which, +i); }
  else { if (selected >= 0) { select('pts', -1); render(); } return; }
  svg.setPointerCapture(e.pointerId);
  e.preventDefault();
  render();
});
svg.addEventListener('pointermove', e => {
  if (!dragging) return;
  const p = toModel(e);
  if (dragging.side) moveHandle(dragging.which, dragging.i, dragging.side, p.x, p.y, e.altKey);
  else {
    // the base corner moves the whole layer up or down: its lift above the base line
    if (dragging.which === 'pts' && dragging.i === 0) setLift(state.upsideDown ? p.v - fit.flipH : p.v);
    movePoint(dragging.which, dragging.i, p.x, p.y);
  }
  attachTrim(state);
  render();
});
const endDrag = () => { if (dragging) { dragging = null; render(); persist(); } };
svg.addEventListener('pointerup', endDrag);
svg.addEventListener('pointercancel', endDrag);
svg.addEventListener('dblclick', e => {
  if (!editing) return;
  const ha = e.target.closest('[data-i]');
  if (ha) {
    const [which, si] = ha.dataset.i.split(','), i = +si;
    if (i > 0 && i < line(which).length - 1) setPointMode(i, pointMode(i, which) === 'smooth' ? 'sharp' : 'smooth', which);
  } else if (!e.target.closest('[data-h]')) {
    const p = toModel(e);
    addPointAt(Math.abs(p.x), p.y, 12 / (fit.s * kPrimary()));
  }
  render(); persist();
});
document.addEventListener('keydown', e => {
  if ((e.key === 'Delete' || e.key === 'Backspace') && !/INPUT|TEXTAREA|SELECT/.test(document.activeElement.tagName) && selected > 0) {
    removePoint(selected); render(); persist(); e.preventDefault();
  }
});

document.querySelectorAll('.seg[data-key]').forEach(sg => sg.addEventListener('click', e => {
  const b = e.target.closest('button'); if (!b) return;
  prefs[sg.dataset.key] = b.dataset.v;
  if (sg.dataset.key === 'view') { fit = null; if (selLine === 'trimPts' && b.dataset.v !== 'thrown') select('pts', -1); }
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
$('name').addEventListener('input', e => { doc.name = e.target.value; persist(); });

$('addPt').addEventListener('click', () => { addPointInBiggestGap(); render(); persist(); });
$('delPt').addEventListener('click', () => { removePoint(selected); render(); persist(); });
$('trimTool').addEventListener('click', () => { toggleTrimOutline(); fit = null; render(); persist(); });
$('trimNote').addEventListener('click', e => {
  if (e.target.id !== 'trimRemove') return;
  state.trimOff = true; select('pts', -1); fit = null; render(); persist();
});
$('editToggle').addEventListener('click', () => { editing = !editing; if (!editing) select('pts', -1); render(); });

new ResizeObserver(() => { fit = null; render(); }).observe(svg);
matchMedia('(max-width: 800px)').addEventListener('change', () => { editing = !isMobile(); render(); });

return {
  // Show a design. Keeps the selection only when reloading the same design after a sync.
  load(design, { keepSelection = false } = {}) {
    const s = sanitize(design);
    if (!s) return false;
    if (dragging) return false; // never yank a point out from under a drag
    doc = s;
    active = keepSelection ? Math.min(active, doc.layers.length - 1) : 0;
    state = doc.layers[active];
    renamingLayer = -1;
    if (!keepSelection || selected >= line().length) select('pts', -1);
    fit = null; render();
    return true;
  },
  isBusy: () => !!dragging,
  design: () => clone(doc),
  compute,
};
}
