// Pottery Planner geometry. Pure functions, no DOM: the web app, the tests and the
// fixture generator all use this file, and the iPhone app's Swift port must match it.
//
// All geometry is stored as fired dimensions in cm. Profile anchors run from the
// base corner (first) up the outer wall to the rim (last); x is radius, y is height.
// Each anchor has bezier handles (hin/hout) as offsets, and a type: 'smooth' keeps
// the two handles in line, 'sharp' lets them move independently.

export const MAX_WALL_POINTS = 5;
export const MAX_TRIM_POINTS = 5;
export const MAX_LAYERS = 8;
export const ML_PER_FLOZ = 29.5735;
export const G_PER_LB = 453.592;
export const DESIGN_KEYS = ['shrink', 'wall', 'floor', 'fill', 'density', 'trim'];

export const DEFAULT_DESIGN = Object.freeze({
  name: 'Untitled pot',
  shrink: 12, wall: 0.55, floor: 0.7, fill: 1.0, density: 1.9, trim: 10,
  pts: withAutoHandles([{ x: 3.8, y: 0 }, { x: 4.4, y: 3 }, { x: 4.3, y: 7 }, { x: 4.0, y: 10 }]),
});

export function clone(o) { return JSON.parse(JSON.stringify(o)); }

// Anchors from a file: numbers checked, handles added to files from before handles existed.
// Returns null if a point has no usable position.
function cleanAnchors(list, max) {
  const okH = h => h && isFinite(+h.dx) && isFinite(+h.dy);
  const hadHandles = list.every(p => p && okH(p.hin) && okH(p.hout));
  let pts = list.slice(0, max).map(p => ({
    x: +p?.x, y: +p?.y, type: p?.type === 'sharp' ? 'sharp' : 'smooth',
    hin: okH(p?.hin) ? { dx: +p.hin.dx, dy: +p.hin.dy } : { dx: 0, dy: 0 },
    hout: okH(p?.hout) ? { dx: +p.hout.dx, dy: +p.hout.dy } : { dx: 0, dy: 0 },
  }));
  if (pts.some(p => !isFinite(p.x) || !isFinite(p.y))) return null;
  if (!hadHandles) pts = withAutoHandles(pts);
  pts[0].y = 0;
  return pts;
}

// One pot from a file: { name, shrink, wall, floor, fill, density, trim, pts[, trimPts, trimOff, hidden, upsideDown] },
// or null. `name` is the layer's own name ('' for none, shown as "Layer 1" and so on).
// trimPts, the optional trim outline, is left out when there isn't one. trimOff: true keeps
// a drawn outline while it's switched off, so switching it back on brings it back.
export function sanitizeLayer(o) {
  if (!o || !Array.isArray(o.pts) || o.pts.length < 2) return null;
  const s = { ...clone(DEFAULT_DESIGN), ...o };
  s.pts = cleanAnchors(o.pts, MAX_WALL_POINTS + 2);
  if (!s.pts) return null;
  for (const k of DESIGN_KEYS) s[k] = isFinite(+s[k]) ? +s[k] : DEFAULT_DESIGN[k];
  const out = { name: typeof o.name === 'string' ? o.name : '', pts: s.pts };
  for (const k of DESIGN_KEYS) out[k] = s[k];
  const trimPts = Array.isArray(o.trimPts) && o.trimPts.length >= 2 ? cleanAnchors(o.trimPts, MAX_TRIM_POINTS) : null;
  if (trimPts) out.trimPts = trimPts;
  if (trimPts && o.trimOff === true) out.trimOff = true;
  if (o.hidden === true) out.hidden = true;
  // upsideDown: thrown upside down, so drawn with the rim on the base line. Only the drawing
  // and the 3D view turn over; the pot's own sizes, capacity and clay don't change.
  if (o.upsideDown === true) out.upsideDown = true;
  // lift: fired cm the layer stands above (or below) the base line (a lid on its pot, say);
  // left out at 0
  const lift = +o.lift;
  if (isFinite(lift) && lift !== 0) out.lift = lift;
  return out;
}

// Accepts a .pot.json object (or anything shaped like a design) and returns a clean
// design { name, layers: [layer, …] }, or null. A design has one or more layers, each a
// pot of its own drawn in the same view. Files from before layers existed (version 2)
// are one pot at the top level and become a single layer.
export function sanitize(o) {
  if (!o || typeof o !== 'object') return null;
  let layers = Array.isArray(o.layers) ? o.layers.slice(0, MAX_LAYERS).map(sanitizeLayer).filter(Boolean) : [];
  if (!layers.length) {
    const only = sanitizeLayer(o);
    if (!only) return null;
    only.name = ''; delete only.hidden; delete only.upsideDown; delete only.lift;
    layers = [only];
  }
  return { name: typeof o.name === 'string' && o.name ? o.name : DEFAULT_DESIGN.name, layers };
}

// A layer's name as shown: its own, or "Layer 2" and so on.
export const layerName = (layer, i) => (layer.name && layer.name.trim()) || `Layer ${i + 1}`;

// One pot's fields as stored, without empty optional keys.
function layerFields(l) {
  const { shrink, wall, floor, fill, density, trim, pts, trimPts } = l;
  const f = { shrink, wall, floor, fill, density, trim, pts };
  if (Array.isArray(trimPts) && trimPts.length >= 2) {
    f.trimPts = trimPts;
    if (l.trimOff) f.trimOff = true;
  }
  return f;
}

// True when a design needs the layers list in its file: more than one layer, or a single
// layer that has been named, hidden or turned upside down. Otherwise it's saved exactly as
// before layers.
export const needsLayers = d => d.layers.length > 1 || !!d.layers[0].name || !!d.layers[0].hidden || !!d.layers[0].upsideDown || !!d.layers[0].lift;

// The shared design format: what .pot.json files hold, and what the database stores
// in designs.data (without the name, which has its own column there). The first layer is
// always at the top level too, as in version 2, so older app versions still open the
// design (they see the first layer only).
export function toPotFile(design) {
  const d = design.layers ? design : sanitize(design);
  const f = { app: 'pottery-planner', version: 2, units: 'fired cm', name: d.name, ...layerFields(d.layers[0]) };
  if (needsLayers(d)) {
    f.version = 3;
    f.layers = d.layers.map(l => {
      const o = {};
      if (l.name) o.name = l.name;
      if (l.hidden) o.hidden = true;
      if (l.upsideDown) o.upsideDown = true;
      if (l.lift) o.lift = l.lift;
      return { ...o, ...layerFields(l) };
    });
  }
  return f;
}

// A new layer to go with `from`: the same clay and walls, three quarters the size.
export function newLayer(from) {
  const l = clone(from);
  const f = 0.75;
  for (const p of l.pts) { p.x *= f; p.y *= f; p.hin.dx *= f; p.hin.dy *= f; p.hout.dx *= f; p.hout.dy *= f; }
  l.pts[0].x = Math.max(0.3, l.pts[0].x);
  l.name = '';
  delete l.trimPts; delete l.trimOff; delete l.hidden; delete l.upsideDown; delete l.lift;
  return l;
}

// Every layer's results, and the clay they need together.
export function designTotals(d) {
  const layers = d.layers.map(l => { const r = compute(l); return { r, clay: rawClay(l, r) }; });
  return {
    layers,
    // upside-down layers (lids and the like) hold nothing as they sit, so they don't add capacity
    capacity: layers.reduce((a, x, i) => a + (d.layers[i].upsideDown ? 0 : x.r.brimVol), 0),
    clay: layers.reduce((a, x) => a + x.clay.total, 0),
  };
}

// ---------- geometry ----------

export const hlen = h => Math.hypot(h.dx, h.dy);

// Handles for a smooth curve, pointing along the line between the neighbours.
export function autoHandle(pts, i) {
  const p = pts[i], a = pts[i - 1], b = pts[i + 1];
  p.type = p.type || 'smooth';
  if (!a) { p.hin = { dx: 0, dy: 0 }; p.hout = { dx: (b.x - p.x) / 3, dy: (b.y - p.y) / 3 }; return; }
  if (!b) { p.hout = { dx: 0, dy: 0 }; p.hin = { dx: (a.x - p.x) / 3, dy: (a.y - p.y) / 3 }; return; }
  let tx = b.x - a.x, ty = b.y - a.y; const L = Math.hypot(tx, ty) || 1; tx /= L; ty /= L;
  const lo = Math.hypot(b.x - p.x, b.y - p.y) / 3, li = Math.hypot(p.x - a.x, p.y - a.y) / 3;
  p.hout = { dx: tx * lo, dy: ty * lo };
  p.hin = { dx: -tx * li, dy: -ty * li };
}
export function withAutoHandles(pts) {
  pts = pts.map(p => ({ x: p.x, y: p.y, type: 'smooth' }));
  pts.forEach((_, i) => autoHandle(pts, i));
  return pts;
}

export function segCtrl(pts, i) {
  const a = pts[i], b = pts[i + 1];
  return [a, { x: a.x + a.hout.dx, y: a.y + a.hout.dy }, { x: b.x + b.hin.dx, y: b.y + b.hin.dy }, b];
}
export function bez(c, t) {
  const u = 1 - t, A = u * u * u, B = 3 * u * u * t, C = 3 * u * t * t, D = t * t * t;
  return { x: A * c[0].x + B * c[1].x + C * c[2].x + D * c[3].x, y: A * c[0].y + B * c[1].y + C * c[2].y + D * c[3].y };
}

export function sampleOuter(pts, per = 48) {
  const out = [];
  for (let i = 0; i < pts.length - 1; i++) {
    const c = segCtrl(pts, i);
    for (let j = 0; j < per; j++) {
      const q = bez(c, j / per); q.x = Math.max(0, q.x);
      if (j === 0 && i > 0 && pts[i].type === 'sharp') q.corner = true;
      out.push(q);
    }
  }
  const last = pts[pts.length - 1];
  out.push({ x: last.x, y: last.y });
  return out;
}

function segIntersect(a, b, c, d) {
  const rx = b.x - a.x, ry = b.y - a.y, sx = d.x - c.x, sy = d.y - c.y;
  const den = rx * sy - ry * sx;
  if (Math.abs(den) < 1e-12) return null;
  const t = ((c.x - a.x) * sy - (c.y - a.y) * sx) / den;
  const u = ((c.x - a.x) * ry - (c.y - a.y) * rx) / den;
  return t > 0 && t < 1 && u > 0 && u < 1 ? { x: a.x + rx * t, y: a.y + ry * t } : null;
}

// Cut out the little loops an offset curve makes where the wall bends tighter than its thickness.
function removeLoops(p, W = 90) {
  const out = [];
  let i = 0;
  while (i < p.length) {
    out.push(p[i]);
    if (i + 1 >= p.length) break;
    let cut = -1, hit = null;
    for (let j = Math.min(p.length - 2, i + W); j >= i + 2; j--) {
      const x = segIntersect(p[i], p[i + 1], p[j], p[j + 1]);
      if (x) { cut = j; hit = x; break; }
    }
    if (cut >= 0) { out.push(hit); i = cut + 1; } else i++;
  }
  return out;
}

// Offset the outer wall inward by the wall thickness, measured perpendicular to the wall.
// Sharp corners get a mitred inner corner so the wall keeps its full thickness there.
function offsetInward(poly, t) {
  const n = poly.length, raw = [];
  const unit = (a, b) => { const x = b.x - a.x, y = b.y - a.y, L = Math.hypot(x, y) || 1; return { x: x / L, y: y / L }; };
  for (let i = 0; i < n; i++) {
    const p = poly[i];
    let q;
    if (p.corner && i > 0 && i < n - 1) {
      const t1 = unit(poly[i - 1], p), t2 = unit(p, poly[i + 1]);
      const n1 = { x: -t1.y, y: t1.x }, n2 = { x: -t2.y, y: t2.x };
      let mx = n1.x + n2.x, my = n1.y + n2.y;
      const d = 1 + n1.x * n2.x + n1.y * n2.y;
      let f = d > 1e-3 ? t / d : 0;
      if (Math.hypot(mx, my) * f > 4 * t) f = 4 * t / (Math.hypot(mx, my) || 1); // cap needle-sharp spikes
      q = { x: p.x + mx * f, y: p.y + my * f };
    } else {
      const tg = unit(poly[Math.max(i - 1, 0)], poly[Math.min(i + 1, n - 1)]);
      q = { x: p.x - tg.y * t, y: p.y + tg.x * t };
    }
    q.x = Math.max(0, q.x);
    raw.push(q);
  }
  return removeLoops(raw);
}

// Inner wall from the top of the floor up to the inside of the rim.
function innerProfile(outer, wall, floor) {
  const inn = offsetInward(outer, wall);
  const i = inn.findIndex(p => p.y >= floor);
  if (i < 0) return [];
  let start;
  if (i === 0) {
    const a = inn[0], b = inn[1] || inn[0];
    const dx = b.x - a.x, dy = b.y - a.y;
    start = dy > 1e-6 ? { x: Math.max(0, a.x - dx * (a.y - floor) / dy), y: floor } : { x: a.x, y: floor };
  } else {
    const a = inn[i - 1], b = inn[i], w = (floor - a.y) / (b.y - a.y);
    start = { x: a.x + (b.x - a.x) * w, y: floor };
  }
  const rest = inn.slice(i).filter(p => !(p.x === start.x && p.y === start.y));
  return [start, ...rest.map(p => ({ x: p.x, y: p.y }))];
}

// The part of a closed loop at or below a liquid level (Sutherland–Hodgman against one line).
// Works for any simple loop: pieces joined along the level line add no volume.
export function clipBelow(loop, level) {
  const out = [];
  for (let i = 0; i < loop.length; i++) {
    const a = loop[i], b = loop[(i + 1) % loop.length];
    const ain = a.y <= level, bin = b.y <= level;
    if (ain) out.push(a);
    if (ain !== bin) {
      const w = (level - a.y) / (b.y - a.y);
      out.push({ x: a.x + (b.x - a.x) * w, y: level });
    }
  }
  return out;
}

// Volume of revolution about the vertical axis for a closed profile loop: ∮ πx² dy.
// Signed: positive when the loop runs up its outer side and down its inner side.
export function signedLoopVolume(loop) {
  let v = 0;
  for (let i = 0; i < loop.length; i++) {
    const a = loop[i], b = loop[(i + 1) % loop.length];
    v += (b.y - a.y) * (a.x * a.x + a.x * b.x + b.x * b.x);
  }
  return v * Math.PI / 3;
}
export const loopVolume = loop => Math.abs(signedLoopVolume(loop));

// Heights where two edges of a closed loop properly cross (not where neighbours meet).
// A profile that folds back on itself, like a rim turned in to make a lid gallery, gives a
// clay section whose wall bands overlap, and the loop crosses itself there.
export function loopCrossings(loop) {
  const n = loop.length, segs = [];
  for (let i = 0; i < n; i++) {
    const a = loop[i], b = loop[(i + 1) % n];
    segs.push({ i, a, b, y0: Math.min(a.y, b.y), y1: Math.max(a.y, b.y) });
  }
  segs.sort((p, q) => p.y0 - q.y0 || p.i - q.i);
  const ys = [];
  for (let j = 0; j < n; j++) {
    const s1 = segs[j];
    for (let k = j + 1; k < n && segs[k].y0 <= s1.y1; k++) {
      const s2 = segs[k], d = Math.abs(s1.i - s2.i);
      if (d === 1 || d === n - 1) continue;
      const rx = s1.b.x - s1.a.x, ry = s1.b.y - s1.a.y, sx = s2.b.x - s2.a.x, sy = s2.b.y - s2.a.y;
      const den = rx * sy - ry * sx;
      if (Math.abs(den) < 1e-12) continue;
      const qx = s2.a.x - s1.a.x, qy = s2.a.y - s1.a.y;
      const t = (qx * sy - qy * sx) / den, u = (qx * ry - qy * rx) / den;
      if (t > 1e-9 && t < 1 - 1e-9 && u > 1e-9 && u < 1 - 1e-9) ys.push(s1.a.y + t * ry);
    }
  }
  return ys;
}

// Volume of revolution of the region a closed loop encloses, counting overlaps once
// (nonzero winding). Same as loopVolume for a loop that doesn't cross itself; for one that
// does, it's worked out exactly slab by slab between the loop's corners and crossings.
export function regionVolume(loop) {
  const crossings = loopCrossings(loop);
  if (!crossings.length) return loopVolume(loop);
  const n = loop.length;
  const ys = [...loop.map(p => p.y), ...crossings].sort((a, b) => a - b);
  const xAt = (a, b, y) => a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y);
  let v = 0;
  for (let k = 0; k < ys.length - 1; k++) {
    const y0 = ys[k], y1 = ys[k + 1];
    if (y1 - y0 < 1e-12) continue;
    const ym = (y0 + y1) / 2, hits = [];
    for (let i = 0; i < n; i++) {
      const a = loop[i], b = loop[(i + 1) % n];
      if ((a.y <= ym) === (b.y <= ym)) continue;
      hits.push({ i, xm: xAt(a, b, ym), x0: xAt(a, b, y0), x1: xAt(a, b, y1), w: b.y > a.y ? 1 : -1 });
    }
    hits.sort((p, q) => p.xm - q.xm || p.i - q.i);
    let wind = 0;
    for (let h = 0; h < hits.length - 1; h++) {
      wind += hits[h].w;
      if (wind === 0) continue;
      const L = hits[h], R = hits[h + 1];
      // x is linear across the slab, so Simpson's rule is exact for x²
      const f = (xl, xr) => xr * xr - xl * xl;
      v += (y1 - y0) / 6 * (f(L.x0, R.x0) + 4 * f(L.xm, R.xm) + f(L.x1, R.x1));
    }
  }
  return Math.abs(v) * Math.PI;
}

// ---------- trim outline ----------
// An optional second outline, drawn around the lower pot: the clay as thrown, before
// trimming. It starts on the base line, outside the base corner, and ends on the outer
// wall. The clay between it and the finished wall is what gets trimmed away.

// True when there is a trim outline and it's switched on.
export const hasTrimOutline = s => Array.isArray(s.trimPts) && s.trimPts.length >= 2 && !s.trimOff;

// The point on a sampled profile nearest to p: { x, y, i } where the point lies on
// the stretch from sample i to i + 1.
export function nearestOnProfile(outer, p) {
  let best = { d: Infinity, x: outer[0].x, y: outer[0].y, i: 0 };
  for (let i = 0; i < outer.length - 1; i++) {
    const a = outer[i], b = outer[i + 1], dx = b.x - a.x, dy = b.y - a.y, L2 = dx * dx + dy * dy;
    const t = L2 > 0 ? Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / L2)) : 0;
    const x = a.x + dx * t, y = a.y + dy * t, d = Math.hypot(p.x - x, p.y - y);
    if (d < best.d) best = { d, x, y, i };
  }
  return best;
}

// The trimmed-away region as a closed loop: up the trim outline, onto the wall where it
// ends, down the wall to the base corner, and back along the base line.
export function trimLoop(s, outer) {
  if (!hasTrimOutline(s)) return null;
  const t = sampleOuter(s.trimPts, 24);
  const j = nearestOnProfile(outer, t[t.length - 1]);
  return [...t, { x: j.x, y: j.y }, ...outer.slice(0, j.i + 1).reverse()];
}

// Keeps a trim outline attached: its start on the base line outside the base corner,
// its end on the outer wall. Call after any edit to the wall or the outline.
export function attachTrim(s) {
  if (!hasTrimOutline(s)) return;
  const t = s.trimPts, first = t[0], last = t[t.length - 1];
  first.y = 0; first.x = Math.max(first.x, s.pts[0].x);
  const j = nearestOnProfile(sampleOuter(s.pts), last);
  last.x = j.x; last.y = j.y;
}

// A starting trim outline: a wider, thicker foot that rises to meet the wall a third of
// the way up.
export function defaultTrimOutline(s) {
  const outer = sampleOuter(s.pts);
  let H = 0;
  for (const p of outer) H = Math.max(H, p.y);
  const join = outer.find(p => p.y >= H * 0.3) || outer[outer.length - 1];
  const base = s.pts[0];
  const sx = Math.max(base.x + 0.8, base.x + (join.x - base.x) * 0.6);
  return withAutoHandles([{ x: sx, y: 0 }, { x: Math.max(sx, join.x) + 0.3, y: join.y * 0.5 }, { x: join.x, y: join.y }]);
}

// The profile can go anywhere: the rim may sit below the shoulder or reach the axis to close
// the form. Capacity is the cavity below the rim's inner edge (or all of it, when closed).
export function compute(s) {
  const outer = sampleOuter(s.pts);
  let H = 0;
  for (const p of outer) H = Math.max(H, p.y);
  const res = { outer, H, warn: [] };
  let mr = { r: 0, y: 0 };
  for (const p of outer) if (p.x > mr.r) mr = { r: p.x, y: p.y };
  res.maxR = mr.r; res.maxY = mr.y;

  const inner = s.floor < H ? innerProfile(outer, s.wall, s.floor) : [];
  res.inner = inner;
  if (inner.length < 2) {
    res.warn.push('The floor is thicker than the pot is tall.');
    Object.assign(res, { ok: false, clay: loopVolume([{ x: 0, y: 0 }, ...outer, { x: 0, y: outer[outer.length - 1].y }]), brimVol: 0, fillVol: 0, depth: 0, inRimR: 0, inMaxR: 0, inMaxY: 0, inFloorR: 0, closed: false });
    addTrim(s, res);
    return res;
  }
  res.ok = true;
  const end = inner[inner.length - 1];
  res.closed = end.x <= 1e-3;
  let top = -Infinity;
  for (const p of inner) top = Math.max(top, p.y);
  const rimY = outer[outer.length - 1].y;
  res.brim = res.closed ? top : Math.min(rimY, end.y);
  res.depth = res.brim - s.floor;
  res.fillLevel = Math.max(s.floor, res.brim - s.fill);
  const cavity = [{ x: 0, y: s.floor }, ...inner, { x: 0, y: end.y }];
  res.cavBrim = clipBelow(cavity, res.brim);
  res.cavFill = clipBelow(cavity, res.fillLevel);
  res.brimVol = regionVolume(res.cavBrim);
  res.fillVol = res.fillLevel > s.floor ? regionVolume(res.cavFill) : 0;
  res.fillLineR = 0;
  for (const p of res.cavFill) if (Math.abs(p.y - res.fillLevel) < 1e-9) res.fillLineR = Math.max(res.fillLineR, p.x);
  res.clayChain = [...outer, ...inner.slice().reverse()];
  res.clay = regionVolume([{ x: 0, y: 0 }, ...res.clayChain, { x: 0, y: s.floor }]);
  addTrim(s, res);

  res.inRimR = end.x;
  res.inFloorR = inner[0].x;
  let im = { r: 0, y: 0 };
  for (const p of res.cavBrim) if (p.x > im.r) im = { r: p.x, y: p.y };
  res.inMaxR = im.r; res.inMaxY = im.y;

  // Touching the axis is fine where the form closes at the rim, not anywhere else.
  let lastOff = inner.length - 1;
  while (lastOff >= 0 && inner[lastOff].x <= 1e-3) lastOff--;
  if (inner.slice(0, Math.max(lastOff, 0)).some(p => p.x <= 1e-3)) {
    res.warn.push('The walls meet in the middle: the wall is too thick for this form.');
  }
  return res;
}

// trimVol: fired cm³ of clay the trim outline adds outside the finished wall (0 without one).
function addTrim(s, res) {
  res.trimLoop = trimLoop(s, res.outer);
  res.trimVol = res.trimLoop ? Math.max(0, signedLoopVolume(res.trimLoop)) : 0;
}

export const shrinkFactor = s => 1 / (1 - Math.min(s.shrink, 60) / 100);
export function maxRadius(pts) { let m = 0; for (const p of sampleOuter(pts, 24)) m = Math.max(m, p.x); return m; }
export function scaleX(p, f) { p.x *= f; p.hin.dx *= f; p.hout.dx *= f; }

// Raw clay weight in grams, as shown in the results panel. With a trim outline, the
// trimmings are the clay it encloses and the percentage is ignored; without one, the
// trimming allowance percentage is added instead.
export function rawClay(s, r = compute(s)) {
  const k3 = shrinkFactor(s) ** 3;
  const wet = r.clay * k3 * s.density;
  const fromOutline = hasTrimOutline(s);
  const trimmed = fromOutline ? r.trimVol * k3 * s.density : wet * s.trim / 100;
  return { inPot: wet, trimmed, total: wet + trimmed, fromOutline, wetVolume: r.clay * k3 };
}
