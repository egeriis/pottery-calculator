// A look-only 3D view of the design: each shown layer turned on the wheel from its
// cross-section, in its layer colour. Drag to turn it, scroll or pinch to zoom. "Cut away"
// opens a quarter so the walls, floor and any nested layers show. three.js is loaded only
// when the view is first opened. The iPhone app draws the same thing (Pot3DView.swift).
import { compute, shrinkFactor } from './geometry.js';
// Thrown view: a layer's trim allowance is drawn in its colour mixed this far toward a
// pale sand, so it reads as the same clay but clearly not part of the finished pot.
export const TRIM_SAND = '#e3c49b', TRIM_MIX = 0.5;
import { layerColor } from './colors.js';

// The closed cross-section of one layer, from the centre of the base round the clay and
// back to the centre of the floor (x = radius, y = height, fired cm). A pot whose wall
// can't be offset is drawn solid.
export function sectionLoop(r) {
  const chain = r.ok ? r.clayChain : r.outer;
  const end = r.ok ? r.inner[0].y : chain[chain.length - 1].y;
  const loop = [{ x: 0, y: 0 }, ...chain, { x: 0, y: end }];
  // drop repeated points, so every segment has a direction
  return loop.filter((p, i) => i === 0 || Math.hypot(p.x - loop[i - 1].x, p.y - loop[i - 1].y) > 1e-4);
}

// The clay a trim outline adds outside the wall, closed along the base line, or null.
// Same direction as sectionLoop: up the outside, down the inside.
export function trimSectionLoop(r) {
  if (!r.trimLoop || r.trimVol <= 0) return null;
  const loop = [...r.trimLoop, r.trimLoop[0]];
  return loop.filter((p, i) => i === 0 || Math.hypot(p.x - loop[i - 1].x, p.y - loop[i - 1].y) > 1e-4);
}

// A loop turned upside down within height H (rim on the base line), run backwards so it
// still goes up the outside and its normals still point out.
export function flipLoop(loop, H) {
  return loop.map(p => ({ x: p.x, y: H - p.y })).reverse();
}

// Corners sharper than this get a crisp edge; gentler bends are shaded smooth.
const CREASE = Math.cos(35 * Math.PI / 180);

// Positions and normals of the loop turned about the y axis from a0 to a1 (radians).
// Each segment of the loop is its own band, so creases stay crisp.
export function latheMesh(loop, a0, a1, steps) {
  const n = loop.length, seg = [];
  for (let i = 0; i < n - 1; i++) {
    const dx = loop[i + 1].x - loop[i].x, dy = loop[i + 1].y - loop[i].y, L = Math.hypot(dx, dy);
    seg.push({ nx: dy / L, ny: -dx / L }); // outward when the loop runs up the outside
  }
  const blend = (a, b) => {
    if (!a || !b || a.nx * b.nx + a.ny * b.ny < CREASE) return null;
    const x = a.nx + b.nx, y = a.ny + b.ny, L = Math.hypot(x, y) || 1;
    return { nx: x / L, ny: y / L };
  };
  const pos = [], nor = [];
  for (let i = 0; i < n - 1; i++) {
    const s = seg[i];
    const nA = blend(seg[i - 1], s) || s, nB = blend(s, seg[i + 1]) || s;
    const A = loop[i], B = loop[i + 1];
    for (let k = 0; k < steps; k++) {
      const t0 = a0 + (a1 - a0) * k / steps, t1 = a0 + (a1 - a0) * (k + 1) / steps;
      const c0 = Math.cos(t0), s0 = Math.sin(t0), c1 = Math.cos(t1), s1 = Math.sin(t1);
      const v = (p, c, sn) => [p.x * c, p.y, -p.x * sn];
      const nv = (m, c, sn) => [m.nx * c, m.ny, -m.nx * sn];
      // counter-clockwise seen from the side the normal points to
      const quad = [[A, nA, c0, s0], [B, nB, c1, s1], [B, nB, c0, s0], [A, nA, c0, s0], [A, nA, c1, s1], [B, nB, c1, s1]];
      for (const [p, m, c, sn] of quad) { pos.push(...v(p, c, sn)); nor.push(...nv(m, c, sn)); }
    }
  }
  return { pos: new Float32Array(pos), nor: new Float32Array(nor) };
}

function cssColor(value) {
  const m = /^var\((--[\w-]+)\)$/.exec(value);
  return m ? getComputedStyle(document.documentElement).getPropertyValue(m[1]).trim() : value;
}

let three = null;
async function loadThree() {
  if (!three) {
    const [T, { OrbitControls }] = await Promise.all([import('three'), import('three/examples/jsm/controls/OrbitControls.js')]);
    three = { T, OrbitControls };
  }
  return three;
}

export function createView3d({ getDesign, getView }) {
  const $ = id => document.getElementById(id);
  const dlg = $('view3dDlg'), host = $('view3dCanvas');
  let ctx = null, view = 'fired', cut = false;

  function shownLayers(design) {
    const out = design.layers.map((l, i) => ({ l, i })).filter(x => !x.l.hidden);
    return out.length ? out : [{ l: design.layers[0], i: 0 }];
  }

  function paintControls() {
    dlg.querySelectorAll('[data-v3]').forEach(b => b.classList.toggle('on', b.dataset.v3 === view));
    $('view3dCut').classList.toggle('on', cut);
    $('view3dCut').setAttribute('aria-pressed', String(cut));
  }

  function build() {
    const { T } = three, { scene, group } = ctx;
    for (const m of group.children.slice()) { m.geometry.dispose(); m.material.dispose(); group.remove(m); }
    const design = getDesign();
    const layers = shownLayers(design);
    // cut away the quarter facing the camera's start position (from 190° to 280°)
    const deg = Math.PI / 180;
    const a0 = cut ? 280 * deg : 0, a1 = cut ? 550 * deg : 2 * Math.PI;
    let R = 0.1, H = -Infinity, lo = Infinity;
    const addSolid = (loop, color, capColor, i) => {
      // later layers win where two share a surface (pots on the same base, say)
      const mat = new T.MeshStandardMaterial({ color, roughness: 0.82, metalness: 0, side: T.DoubleSide, polygonOffset: true, polygonOffsetFactor: -i, polygonOffsetUnits: -4 * i });
      const { pos, nor } = latheMesh(loop, a0, a1, cut ? 72 : 96);
      const g = new T.BufferGeometry();
      g.setAttribute('position', new T.BufferAttribute(pos, 3));
      g.setAttribute('normal', new T.BufferAttribute(nor, 3));
      group.add(new T.Mesh(g, mat));
      if (cut) {
        // the cut faces show the section, lighter than the outside
        const shape = new T.Shape(loop.map(p => new T.Vector2(p.x, p.y)));
        for (const a of [a0, a1]) {
          const cg = new T.ShapeGeometry(shape);
          cg.rotateY(a);
          group.add(new T.Mesh(cg, new T.MeshStandardMaterial({ color: capColor, roughness: 1, side: T.DoubleSide })));
        }
      }
    };
    const panel = () => new T.Color(cssColor('var(--panel)'));
    for (const { l, i } of layers) {
      const k = view === 'thrown' ? shrinkFactor(l) : 1;
      const r = compute(l);
      const lift = l.lift || 0;
      const turn = lp => (l.upsideDown ? flipLoop(lp, r.H) : lp).map(p => ({ x: p.x * k, y: (p.y + lift) * k }));
      const loop = turn(sectionLoop(r));
      for (const p of loop) { R = Math.max(R, p.x); H = Math.max(H, p.y); lo = Math.min(lo, p.y); }
      const color = new T.Color(cssColor(layerColor(i)));
      // (the first layer's cut face matches the section fill of the drawing)
      addSolid(loop, color, i === 0 ? new T.Color(cssColor('var(--clay-fill)')) : color.clone().lerp(panel(), 0.5), i);
      // thrown: the clay that will be trimmed away, around the foot, in a lighter tint
      const trim = view === 'thrown' && trimSectionLoop(r);
      if (trim) {
        const tl = turn(trim);
        for (const p of tl) R = Math.max(R, p.x);
        const tint = color.clone().lerp(new T.Color(TRIM_SAND), TRIM_MIX);
        addSolid(tl, tint, tint.clone().lerp(panel(), 0.4), i);
      }
    }
    // centre on the shown layers, from the lowest base to the highest top
    if (!isFinite(lo)) { lo = 0; H = 0.1; }
    group.position.y = -(H + lo) / 2;
    const tall = H - lo;
    ctx.size = Math.max(2 * R, tall);
    scene.userData.radius = Math.hypot(R, tall / 2);
  }

  function frame(reset) {
    const { camera, controls } = ctx;
    const r = ctx.scene.userData.radius;
    // fit the pot's bounding sphere in the narrower of the two directions
    const vFov = camera.fov * Math.PI / 180, hFov = 2 * Math.atan(Math.tan(vFov / 2) * camera.aspect);
    const dist = r / Math.sin(Math.min(vFov, hFov) / 2) * 1.04;
    controls.minDistance = r * 1.2; controls.maxDistance = dist * 4;
    if (reset) {
      const el = 30 * Math.PI / 180, az = -35 * Math.PI / 180;
      camera.position.set(dist * Math.cos(el) * Math.sin(az), dist * Math.sin(el), dist * Math.cos(el) * Math.cos(az));
      controls.target.set(0, 0, 0);
      controls.update();
    }
  }

  function resize() {
    if (!ctx) return;
    const w = host.clientWidth, h = host.clientHeight;
    ctx.renderer.setSize(w, h, false);
    ctx.camera.aspect = w / Math.max(h, 1);
    ctx.camera.updateProjectionMatrix();
  }

  async function open() {
    view = getView();
    dlg.showModal();
    paintControls();
    const { T, OrbitControls } = await loadThree();
    if (!dlg.open) return;
    const renderer = new T.WebGLRenderer({ antialias: true, alpha: true, preserveDrawingBuffer: true });
    renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
    renderer.outputColorSpace = T.SRGBColorSpace;
    renderer.toneMapping = T.NeutralToneMapping;
    host.replaceChildren(renderer.domElement);
    const scene = new T.Scene();
    scene.add(new T.HemisphereLight(0xfff6ec, 0x40342c, 0.9));
    const key = new T.DirectionalLight(0xfff4e8, 3.2); key.position.set(-6, 7, 5); scene.add(key);
    const fill = new T.DirectionalLight(0xe8f0ff, 0.6); fill.position.set(6, 2, 4); scene.add(fill);
    const rim = new T.DirectionalLight(0xffffff, 1.0); rim.position.set(3, 4, -7); scene.add(rim);
    const group = new T.Group(); scene.add(group);
    const camera = new T.PerspectiveCamera(30, 1, 0.05, 1000);
    const controls = new OrbitControls(camera, renderer.domElement);
    controls.enableDamping = true; controls.enablePan = false; controls.rotateSpeed = 0.8;
    ctx = { renderer, scene, group, camera, controls };
    resize(); build(); frame(true);
    renderer.setAnimationLoop(() => { controls.update(); renderer.render(scene, camera); });
    ctx.ro = new ResizeObserver(resize); ctx.ro.observe(host);
  }

  function close() {
    if (!ctx) return;
    ctx.renderer.setAnimationLoop(null);
    ctx.ro.disconnect();
    ctx.controls.dispose();
    for (const m of ctx.group.children) { m.geometry.dispose(); m.material.dispose(); }
    ctx.renderer.dispose();
    host.replaceChildren();
    ctx = null;
  }

  $('view3dBtn').addEventListener('click', open);
  $('view3dClose').addEventListener('click', () => dlg.close());
  dlg.addEventListener('close', close);
  dlg.querySelectorAll('[data-v3]').forEach(b => b.addEventListener('click', () => {
    view = b.dataset.v3; paintControls(); if (ctx) { build(); frame(false); }
  }));
  $('view3dCut').addEventListener('click', () => { cut = !cut; paintControls(); if (ctx) build(); });
  $('view3dReset').addEventListener('click', () => ctx && frame(true));
  return { open };
}
