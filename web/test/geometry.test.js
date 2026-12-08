import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { compute, sanitize } from '../src/geometry.js';
import { cases, results } from '../../scripts/make-fixtures.mjs';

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
    const a = compute(sanitize(c.design));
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
  const back = g.sanitize(JSON.parse(JSON.stringify(g.toPotFile(d))));
  assert.deepEqual(back.trimPts, d.trimPts);
  const end = d.trimPts[d.trimPts.length - 1], q = g.nearestOnProfile(g.sampleOuter(d.pts), end);
  assert.ok(q.d < 1e-9);
  assert.equal(g.sanitize(g.toPotFile(g.clone(g.DEFAULT_DESIGN))).trimPts, undefined);

  // switched off: kept in the file, but the percentage counts again
  const off = g.sanitize(JSON.parse(JSON.stringify(g.toPotFile({ ...d, trimOff: true }))));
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
