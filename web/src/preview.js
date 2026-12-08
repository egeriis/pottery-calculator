// A small picture of a design's fired cross-section, for the library.
import { compute } from './geometry.js';

export function previewSvg(design, r = compute(design)) {
  const chain = r.ok ? r.clayChain : r.outer;
  const R = Math.max(r.maxR, 0.1), H = Math.max(r.H, 0.1);
  const pad = 0.08 * Math.max(2 * R, H);
  const vb = `${(-R - pad).toFixed(3)} ${(-H - pad).toFixed(3)} ${(2 * R + 2 * pad).toFixed(3)} ${(H + 2 * pad).toFixed(3)}`;
  const pt = (x, y) => `${x.toFixed(3)},${(-y).toFixed(3)}`;
  const mirrored = c => 'M' + c.map(p => pt(p.x, p.y)).join('L') + 'L' + c.slice().reverse().map(p => pt(-p.x, p.y)).join('L') + 'Z';
  const sw = (0.012 * Math.max(2 * R, H)).toFixed(3);
  const water = r.ok && r.cavFill.length > 1 && r.fillLevel > design.floor
    ? `<path d="${mirrored(r.cavFill)}" fill="var(--water-fill)"/>` : '';
  return `<svg viewBox="${vb}" preserveAspectRatio="xMidYMid meet" aria-hidden="true">${water}<path d="${mirrored(chain)}" fill="var(--clay-fill)" stroke="${r.ok ? 'var(--clay)' : 'var(--warn)'}" stroke-width="${sw}" stroke-linejoin="round"/></svg>`;
}
