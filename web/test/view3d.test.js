import test from 'node:test';
import assert from 'node:assert/strict';
import { compute, DEFAULT_DESIGN } from '../src/geometry.js';
import { sectionLoop, latheMesh, trimSectionLoop } from '../src/view3d.js';

test('section loop runs from the base centre round the clay to the floor centre', () => {
  const loop = sectionLoop(compute(DEFAULT_DESIGN));
  assert.deepEqual(loop[0], { x: 0, y: 0 });
  assert.equal(loop.at(-1).x, 0);
  assert.equal(loop.at(-1).y, DEFAULT_DESIGN.floor);
});

test('lathe normals point out of the clay', () => {
  const loop = [{ x: 0, y: 0 }, { x: 5, y: 0 }, { x: 5, y: 10 }, { x: 4, y: 10 }, { x: 4, y: 1 }, { x: 0, y: 1 }];
  const { pos, nor } = latheMesh(loop, 0, 2 * Math.PI, 8);
  assert.equal(pos.length, (loop.length - 1) * 8 * 18);
  for (let v = 0; v < pos.length / 3; v++) {
    const [x, y, z] = pos.slice(3 * v, 3 * v + 3), [nx, , nz] = nor.slice(3 * v, 3 * v + 3);
    const r = Math.hypot(x, z), radial = (nx * x + nz * z) / (r || 1);
    if (Math.abs(r - 5) < 1e-4 && y > 0.01 && y < 9.99) assert.ok(radial > 0.99);
    if (Math.abs(r - 4) < 1e-4 && y > 1.01 && y < 9.99) assert.ok(radial < -0.99);
  }
});

test('trim allowance loop is closed and runs up the outside', async () => {
  const g = await import('../src/geometry.js');
  const l = g.clone(g.DEFAULT_DESIGN);
  assert.equal(trimSectionLoop(g.compute(l)), null);
  l.trimPts = g.defaultTrimOutline(l); g.attachTrim(l);
  const loop = trimSectionLoop(g.compute(l));
  assert.ok(loop.length > 3);
  assert.deepEqual(loop[0], loop[loop.length - 1]);
  assert.ok(g.signedLoopVolume(loop) > 0);
  l.trimOff = true;
  assert.equal(trimSectionLoop(g.compute(l)), null);
});
