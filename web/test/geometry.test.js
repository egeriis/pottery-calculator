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
