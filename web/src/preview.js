// A small picture of a design's fired cross-section, for the library: every shown layer,
// the first in clay with its water, the others outlined in their layer colour.
import { designTotals } from './geometry.js';
import { layerColor } from './colors.js';

export function previewSvg(design, totals = designTotals(design)) {
  const shown = totals.layers.map((x, i) => ({ ...x, i, l: design.layers[i] })).filter(x => !x.l.hidden || x.i === 0);
  let R = 0.1, top = -Infinity, lo = Infinity;
  for (const { r, l } of shown) { R = Math.max(R, r.maxR); top = Math.max(top, (l.lift || 0) + r.H); lo = Math.min(lo, l.lift || 0); }
  const H = Math.max(top - lo, 0.1);
  const pad = 0.08 * Math.max(2 * R, H);
  const vb = `${(-R - pad).toFixed(3)} ${(-top - pad).toFixed(3)} ${(2 * R + 2 * pad).toFixed(3)} ${(H + 2 * pad).toFixed(3)}`;
  // an upside-down layer is turned over within its own height; a lifted one stands higher
  const mirrored = (c, l, r) => {
    const pt = (x, y) => `${x.toFixed(3)},${(-(l.lift || 0) + (l.upsideDown ? y - r.H : -y)).toFixed(3)}`;
    return 'M' + c.map(p => pt(p.x, p.y)).join('L') + 'L' + c.slice().reverse().map(p => pt(-p.x, p.y)).join('L') + 'Z';
  };
  const sw = (0.012 * Math.max(2 * R, H)).toFixed(3);
  const body = shown.map(({ r, i, l }) => {
    const chain = r.ok ? r.clayChain : r.outer;
    if (i > 0) return `<path d="${mirrored(chain, l, r)}" fill="${layerColor(i)}" fill-opacity=".15" stroke="${layerColor(i)}" stroke-width="${sw}" stroke-linejoin="round"/>`;
    const water = r.ok && !l.upsideDown && r.cavFill.length > 1 && r.fillLevel > l.floor ? `<path d="${mirrored(r.cavFill, l, r)}" fill="var(--water-fill)"/>` : '';
    return `${water}<path d="${mirrored(chain, l, r)}" fill="var(--clay-fill)" stroke="${r.ok ? 'var(--clay)' : 'var(--warn)'}" stroke-width="${sw}" stroke-linejoin="round"/>`;
  });
  return `<svg viewBox="${vb}" preserveAspectRatio="xMidYMid meet" aria-hidden="true">${body.join('')}</svg>`;
}
