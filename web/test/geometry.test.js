import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { compute, sanitizeLayer } from '../src/geometry.js';
import { cases, results, files, fileResults } from '../../scripts/make-fixtures.mjs';

// Load the geometry functions from the original single-file app, unchanged, so the
// web app is checked against the calculator Ronni already trusts.
function originalCompute() {
  const html = readFileSync(new URL('../../original/pottery-planner.html', import.meta.url), 'utf8');
  const js = html.slice(html.indexOf('<script>') + 8, html.lastIndexOf('</script>'));
  const start = js.indexOf('const MAX_WALL_POINTS');
  const end = js.indexOf('// ---------- shape edits');
  const src = js.slice(start, end)
    .replace(/^let state = load\(\) \|\| clone\(DEFAULTS\);$/m, 'let state = null;')
    .replace(/^let editing = .*$/m, '')
    .replace(/^const \$ = .*$/m, '')
    .replace(/^const svg = .*$/m, '')
    + '\n;({ compute, sanitize });';
  return vm.runInNewContext(src, { localStorage: { getItem: () => null } });
}

test('matches the original calculator', () => {
  const orig = originalCompute();
  // free-form profiles (rim below the shoulder, closed forms) weren't possible in the original
  for (const c of cases.filter(c => !c.freeForm)) {
    const a = compute(sanitizeLayer(c.design));
    const b = orig.compute(orig.sanitize(c.design));
    for (const k of ['ok', 'H', 'maxR', 'depth', 'brimVol', 'fillVol', 'clay', 'inRimR', 'inMaxR', 'inFloorR']) {
      assert.equal(a[k], b[k], `${c.label}: ${k}`);
    }
  }
});

test('shared fixtures are up to date', () => {
  const fx = JSON.parse(readFileSync(new URL('../../shared/fixtures/geometry.json', import.meta.url), 'utf8'));
  assert.equal(fx.cases.length, cases.length);
  fx.cases.forEach((c, i) => assert.deepEqual(c.expected, results(cases[i].design), c.label));
  assert.equal(fx.files.length, files.length);
  fx.files.forEach((f, i) => assert.deepEqual(f.expected, fileResults(files[i].file), f.label));
});

test('default mug numbers', () => {
  const r = results(cases[0].design);
  assert.ok(r.ok);
  assert.ok(r.brimVol > 300 && r.brimVol < 600, `capacity ${r.brimVol}`);
  assert.ok(r.rawClayTotal > 300 && r.rawClayTotal < 900, `clay ${r.rawClayTotal}`);
});

test('trim outline replaces the trimming percentage', async () => {
  const g = await import('../src/geometry.js');
  const d = g.clone(g.DEFAULT_DESIGN);
  const plain = g.rawClay(d);
  assert.equal(plain.fromOutline, false);
  assert.ok(Math.abs(plain.total - plain.inPot * 1.1) < 1e-9);

  d.trimPts = g.defaultTrimOutline(d);
  g.attachTrim(d);
  const r = g.compute(d), c = g.rawClay(d, r);
  assert.equal(c.fromOutline, true);
  assert.ok(r.trimVol > 0);
  assert.ok(Math.abs(c.trimmed - r.trimVol * g.shrinkFactor(d) ** 3 * d.density) < 1e-9);
  d.trim = 90; // the percentage no longer counts
  assert.ok(Math.abs(g.rawClay(d).total - c.total) < 1e-9);

  // the outline survives the file format and the end stays on the wall
  const back = g.sanitize(JSON.parse(JSON.stringify(g.toPotFile(d)))).layers[0];
  assert.deepEqual(back.trimPts, d.trimPts);
  const end = d.trimPts[d.trimPts.length - 1], q = g.nearestOnProfile(g.sampleOuter(d.pts), end);
  assert.ok(q.d < 1e-9);
  assert.equal(g.sanitize(g.toPotFile(g.clone(g.DEFAULT_DESIGN))).layers[0].trimPts, undefined);

  // switched off: kept in the file, but the percentage counts again
  const off = g.sanitize(JSON.parse(JSON.stringify(g.toPotFile({ ...d, trimOff: true })))).layers[0];
  assert.equal(off.trimOff, true);
  assert.deepEqual(off.trimPts, d.trimPts);
  assert.equal(g.hasTrimOutline(off), false);
  assert.equal(g.compute(off).trimVol, 0);
  assert.equal(g.rawClay(off).fromOutline, false);

  // an outline drawn inside the pot trims nothing
  d.trimPts = g.withAutoHandles([{ x: 3.9, y: 0 }, { x: 3.0, y: 1 }, { x: 4.4, y: 3 }]);
  d.trimPts[0].x = 3.8;
  assert.equal(g.compute(d).trimVol, 0);
});

test('clay counts overlapping wall bands once (a rim folded in for a lid gallery)', async () => {
  const g = await import('../src/geometry.js');
  const c = cases.find(x => x.label === 'rim folded in for a lid gallery');
  const s = g.sanitizeLayer(c.design), r = g.compute(s);
  const loop = [{ x: 0, y: 0 }, ...r.clayChain, { x: 0, y: s.floor }];
  assert.ok(g.loopCrossings(loop).length > 0);
  // brute force: every small cell inside the section (nonzero winding), turned about the axis
  const wind = (px, py) => {
    let w = 0;
    for (let i = 0; i < loop.length; i++) {
      const a = loop[i], b = loop[(i + 1) % loop.length], cr = (b.x - a.x) * (py - a.y) - (px - a.x) * (b.y - a.y);
      if (a.y <= py) { if (b.y > py && cr > 0) w++; } else if (b.y <= py && cr < 0) w--;
    }
    return w;
  };
  let v = 0; const h = 0.02;
  for (let x = h / 2; x < 6; x += h) for (let y = h / 2; y < 8.5; y += h) if (wind(x, y)) v += 2 * Math.PI * x * h * h;
  assert.ok(Math.abs(r.clay - v) / v < 0.01, `${r.clay} vs ${v}`);
  assert.ok(g.signedLoopVolume(loop) > r.clay * 1.05); // the plain formula counted the overlap twice
  // a simple loop gives the same as before
  const plain = g.compute(g.sanitizeLayer(g.clone(g.DEFAULT_DESIGN)));
  assert.equal(g.loopCrossings([{ x: 0, y: 0 }, ...plain.clayChain, { x: 0, y: 0.7 }]).length, 0);
});

test('layers: old designs become one layer and save exactly as before', async () => {
  const g = await import('../src/geometry.js');
  const v2 = g.toPotFile(g.clone(g.DEFAULT_DESIGN));
  const d = g.sanitize(v2);
  assert.equal(d.name, 'Untitled pot');
  assert.equal(d.layers.length, 1);
  assert.equal(d.layers[0].name, '');
  assert.equal(g.layerName(d.layers[0], 0), 'Layer 1');
  // one unnamed layer: the file is version 2 with no layers list, as before
  const again = g.toPotFile(d);
  assert.equal(again.version, 2);
  assert.equal(again.layers, undefined);
  assert.deepEqual(again, v2);
});

test('layers: each layer keeps its own pot and survives the file format', async () => {
  const g = await import('../src/geometry.js');
  const d = g.sanitize(g.clone(g.DEFAULT_DESIGN));
  d.name = 'Nesting bowls';
  const small = g.newLayer(d.layers[0]);
  small.name = 'Small'; small.wall = 0.4; small.trimPts = g.defaultTrimOutline(small); g.attachTrim(small);
  const hidden = { ...g.newLayer(small), hidden: true, shrink: 8 };
  d.layers.push(small, hidden);

  const f = JSON.parse(JSON.stringify(g.toPotFile(d)));
  assert.equal(f.version, 3);
  assert.equal(f.layers.length, 3);
  assert.equal(f.layers[0].name, undefined);
  assert.equal(f.layers[1].name, 'Small');
  assert.equal(f.layers[2].hidden, true);
  // the first layer is mirrored at the top level for older app versions
  assert.deepEqual(f.pts, d.layers[0].pts);
  assert.equal(f.wall, d.layers[0].wall);

  const back = g.sanitize(f);
  assert.equal(back.name, 'Nesting bowls');
  assert.deepEqual(back.layers, d.layers);
  // calculations are per layer
  const t = g.designTotals(back);
  assert.ok(t.layers[1].r.brimVol < t.layers[0].r.brimVol);
  assert.ok(Math.abs(t.layers[1].r.brimVol - t.layers[0].r.brimVol * 0.75 ** 3) > 0); // own wall, not a scaled copy
  assert.ok(t.layers[1].clay.fromOutline);
  assert.ok(Math.abs(t.clay - t.layers.reduce((a, x) => a + x.clay.total, 0)) < 1e-9);

  // upside down: saved per layer, sizes and clay unchanged
  const turned = g.clone(back);
  turned.layers[1].upsideDown = true;
  const tf = JSON.parse(JSON.stringify(g.toPotFile(turned)));
  assert.equal(tf.layers[1].upsideDown, true);
  assert.equal(tf.layers[0].upsideDown, undefined);
  assert.equal(tf.upsideDown, undefined);
  assert.equal(g.sanitize(tf).layers[1].upsideDown, true);
  assert.deepEqual(g.compute(turned.layers[1]).brimVol, t.layers[1].r.brimVol);
  assert.equal(g.newLayer(turned.layers[1]).upsideDown, undefined);
  // a single upside-down layer needs the layers list to remember it
  const one = g.sanitize(g.clone(g.DEFAULT_DESIGN));
  one.layers[0].upsideDown = true;
  assert.equal(g.toPotFile(one).version, 3);
  assert.equal(g.sanitize(g.toPotFile(one)).layers[0].upsideDown, true);

  // lift: saved per layer, left out at 0, nothing else changes
  const lifted = g.clone(back);
  lifted.layers[1].lift = 4.5;
  const lf = JSON.parse(JSON.stringify(g.toPotFile(lifted)));
  assert.equal(lf.layers[1].lift, 4.5);
  assert.equal(lf.layers[0].lift, undefined);
  assert.equal(lf.lift, undefined);
  assert.equal(g.sanitize(lf).layers[1].lift, 4.5);
  assert.equal(g.sanitize({ ...lf, layers: [lf.layers[0], { ...lf.layers[1], lift: -2 }] }).layers[1].lift, -2);
  assert.equal(g.sanitize({ ...lf, layers: [lf.layers[0], { ...lf.layers[1], lift: 'x' }] }).layers[1].lift, undefined);
  assert.equal(g.compute(lifted.layers[1]).brimVol, t.layers[1].r.brimVol);
  const oneLifted = g.sanitize(g.clone(g.DEFAULT_DESIGN));
  oneLifted.layers[0].lift = 2;
  assert.equal(g.sanitize(g.toPotFile(oneLifted)).layers[0].lift, 2);

  // a broken layer is dropped, not the design; no usable layers falls back to the top level
  assert.equal(g.sanitize({ ...f, layers: [f.layers[0], { pts: [] }] }).layers.length, 1);
  assert.equal(g.sanitize({ ...f, layers: [] }).layers.length, 1);
  assert.equal(g.sanitize({ layers: [{ pts: [] }] }), null);
});
