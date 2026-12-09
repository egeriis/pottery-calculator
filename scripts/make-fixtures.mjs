// Writes shared/fixtures/geometry.json: designs and the results the web app computes
// for them. The iPhone app's tests load the same file, so both clients must agree.
// Run from the repo: node scripts/make-fixtures.mjs
import { writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { compute, sanitize, sanitizeLayer, rawClay, layerName, withAutoHandles, DEFAULT_DESIGN, clone } from '../web/src/geometry.js';

const base = clone(DEFAULT_DESIGN);
const pts = xs => withAutoHandles(xs.map(([x, y]) => ({ x, y })));

export const cases = [
  { label: 'default mug', design: base },
  { label: 'thick walls and floor', design: { ...base, wall: 0.9, floor: 1.2, fill: 2 } },
  { label: 'low shrinkage, heavy trim', design: { ...base, shrink: 6, density: 2.1, trim: 60 } },
  { label: 'wide bowl', design: { ...base, name: 'Bowl', pts: pts([[3, 0], [7, 2.5], [9.5, 6], [10, 7.5]]) } },
  { label: 'tall vase with neck', design: { ...base, name: 'Vase', pts: pts([[4, 0], [6.5, 6], [6, 14], [2.5, 20], [3.5, 24]]) } },
  { label: 'straight cylinder', design: { ...base, pts: [
    { x: 4, y: 0, type: 'sharp', hin: { dx: 0, dy: 0 }, hout: { dx: 0, dy: 0 } },
    { x: 4, y: 10, type: 'sharp', hin: { dx: 0, dy: 0 }, hout: { dx: 0, dy: 0 } },
  ] } },
  { label: 'sharp shoulder', design: (() => {
    const p = pts([[3.5, 0], [5.5, 5], [5.5, 6], [3, 11]]);
    p[1].type = 'sharp'; p[1].hout = { dx: 0, dy: 0.3 };
    p[2].type = 'sharp'; p[2].hin = { dx: 0, dy: -0.3 }; p[2].hout = { dx: -0.8, dy: 1.6 };
    return { ...base, pts: p };
  })() },
  { label: 'old file without handles', design: { name: 'Legacy', shrink: 13, wall: 0.6, floor: 0.8, fill: 1.5, density: 1.8, trim: 25,
    pts: [{ x: 3.6, y: 0 }, { x: 4.6, y: 4 }, { x: 4.1, y: 9 }, { x: 4.4, y: 11 }] } },
  { label: 'walls meet in the middle', design: { ...base, wall: 4 } },
  { label: 'floor thicker than pot', design: { ...base, floor: 12 } },
  { label: 'closed form', freeForm: true, design: { ...base, name: 'Closed form', pts: pts([[3, 0], [6, 5], [5, 11], [0, 12]]) } },
  { label: 'bowl with a trim outline', design: { ...base, name: 'Trimmed bowl', trim: 60,
    pts: pts([[3, 0], [7, 2.5], [9.5, 6], [10, 7.5]]),
    trimPts: pts([[5.5, 0], [7.4, 1.2], [6.85, 2.2]]) } },
  { label: 'mug with a straight trim outline', design: { ...base, trimPts: [
    { x: 4.8, y: 0, type: 'sharp', hin: { dx: 0, dy: 0 }, hout: { dx: 0, dy: 0 } },
    { x: 4.8, y: 1.5, type: 'sharp', hin: { dx: 0, dy: 0 }, hout: { dx: 0, dy: 0 } },
    { x: 4.4, y: 3, type: 'sharp', hin: { dx: 0, dy: 0 }, hout: { dx: 0, dy: 0 } },
  ] } },
  { label: 'trim outline without handles', design: { ...base, trimPts: [{ x: 5, y: 0.4 }, { x: 4.3, y: 2 }] } },
  { label: 'rim folded in for a lid gallery', freeForm: true, design: { ...base, name: 'Gallery jar', wall: 0.55, floor: 0.7, pts: [
    [4.3, 0], [5.7, 0], [5.7, 0.65], [5.7, 8.3], [5.16, 8.3], [5.16, 7.25], [4.15, 7.25],
  ].map(([x, y]) => ({ x, y, type: 'sharp', hin: { dx: 0, dy: 0 }, hout: { dx: 0, dy: 0 } })) } },
  { label: 'rim curls in below the shoulder', freeForm: true, design: { ...base, name: 'Curled rim', pts: pts([[3.5, 0], [6, 6], [4.5, 10.5], [3, 8.5]]) } },
];

export function results(design) {
  const s = sanitizeLayer(design);
  const r = compute(s);
  const clay = rawClay(s, r);
  return {
    ok: r.ok, H: r.H, maxR: r.maxR, maxY: r.maxY, depth: r.depth,
    inRimR: r.inRimR, inMaxR: r.inMaxR, inFloorR: r.inFloorR,
    brimVol: r.brimVol, fillVol: r.fillVol, clay: r.clay,
    rawClayInPot: clay.inPot, rawClayTotal: clay.total, trimVol: r.trimVol, rawClayTrimmed: clay.trimmed,
    warnings: r.warn.length,
  };
}

// Whole design files: old single-pot files and files with layers. Both apps must read them
// into the same layers.
const layer = (name, extra) => ({ ...extra, ...(name ? { name } : {}) });
export const files = [
  { label: 'version 2 file, one pot', file: { app: 'pottery-planner', version: 2, units: 'fired cm', ...base, name: 'Mug' } },
  { label: 'version 3 file with three layers', file: {
    app: 'pottery-planner', version: 3, units: 'fired cm', ...base, name: 'Nesting bowls',
    pts: pts([[3, 0], [7, 2.5], [9.5, 6], [10, 7.5]]),
    layers: [
      layer('', { ...base, name: undefined, pts: pts([[3, 0], [7, 2.5], [9.5, 6], [10, 7.5]]) }),
      layer('Medium', { ...base, name: undefined, wall: 0.5, trim: 60, pts: pts([[2.4, 0], [5.4, 2], [7.2, 4.6], [7.6, 5.8]]),
        trimPts: pts([[4, 0], [5.6, 1], [5.3, 1.8]]) }),
      layer('Small', { ...base, name: undefined, hidden: true, shrink: 10, pts: pts([[1.8, 0], [3.8, 1.4], [5, 3.2], [5.3, 4]]) }),
    ],
  } },
  { label: 'version 3 file with an upside-down layer', file: {
    app: 'pottery-planner', version: 3, units: 'fired cm', ...base, name: 'Lidded jar',
    layers: [
      layer('Body', { ...base, name: undefined }),
      layer('Lid', { ...base, name: undefined, upsideDown: true, lift: 13, pts: pts([[1.5, 0], [3.8, 1.2], [4.4, 2]]) }),
    ],
  } },
  { label: 'version 3 file with a broken layer', file: {
    app: 'pottery-planner', version: 3, ...base, name: 'Half broken',
    layers: [{ pts: [{ x: 1 }] }, layer('Fine', { ...base, name: undefined, wall: 0.7 })],
  } },
];

export function fileResults(file) {
  const d = sanitize(JSON.parse(JSON.stringify(file)));
  return {
    name: d.name,
    layers: d.layers.map((l, i) => {
      const r = results(l);
      return { name: layerName(l, i), hidden: !!l.hidden, upsideDown: !!l.upsideDown, lift: l.lift || 0, brimVol: r.brimVol, rawClayTotal: r.rawClayTotal, wall: l.wall };
    }),
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const out = {
    note: 'Generated by scripts/make-fixtures.mjs from web/src/geometry.js. Lengths in fired cm, volumes in ml (cm³), weights in g.',
    cases: cases.map(c => ({ label: c.label, design: c.design, expected: results(c.design) })),
    files: files.map(f => ({ label: f.label, file: f.file, expected: fileResults(f.file) })),
  };
  const path = new URL('../shared/fixtures/geometry.json', import.meta.url);
  writeFileSync(path, JSON.stringify(out, null, 2) + '\n');
  console.log(`wrote ${out.cases.length} cases and ${out.files.length} files`);
}
