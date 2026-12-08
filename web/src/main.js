import './style.css';
import { sanitize, toPotFile, compute, rawClay } from './geometry.js';
import { createEditor } from './editor.js';
import { createLibrary } from './library.js';
import { createSync } from './sync.js';
import { supabase, setupAccount } from './account.js';
import { parseTs } from './time.js';

const $ = id => document.getElementById(id);

const drawer = $('library'), scrim = $('scrim');
let renaming = null, confirmDelete = null;
const dateFmt = new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' });
const esc = s => s.replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

const library = createLibrary();
library.migrateLegacy();
if (!library.list().length) library.create();

let openId = null;
const editor = createEditor({
  onChange(design) {
    if (!openId) return;
    library.update(openId, design);
    sync?.schedule();
  },
});

let account = null;
const sync = supabase ? createSync({ supabase, library, onStatus: s => account?.onStatus(s) }) : null;
if (sync) account = setupAccount({ sync });

function open(id) {
  const d = library.design(id);
  if (!d) return false;
  openId = id;
  library.openId = id;
  editor.load(d);
  renderLibrary();
  return true;
}
function openSomething() {
  if (open(library.openId)) return;
  const first = library.list()[0];
  if (first) open(first.id);
  else open(library.create());
}
openSomething();

// Changes that arrive from another device: reload the open design, or move on if it was deleted.
library.subscribe(origin => {
  if (origin !== 'remote') { renderLibrary(); return; }
  if (!library.list().length) library.create();
  const d = openId && library.design(openId);
  if (!d) openSomething();
  else if (JSON.stringify(d) !== JSON.stringify(stripPrefs(editor.design()))) editor.load(d, { keepSelection: true });
  renderLibrary();
});
const stripPrefs = ({ view, volUnit, wUnit, ...d }) => sanitize(d);

if (sync) {
  addEventListener('focus', () => sync.syncNow());
  addEventListener('online', () => sync.syncNow());
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') sync.syncNow(); });
  setInterval(() => { if (document.visibilityState === 'visible') sync.syncNow(); }, 60_000);
}

// ---------- library panel ----------


function setDrawer(on) {
  drawer.classList.toggle('open', on);
  scrim.hidden = !on;
  drawer.setAttribute('aria-hidden', String(!on));
  if (on) renderLibrary();
}
$('libBtn').addEventListener('click', () => setDrawer(!drawer.classList.contains('open')));
$('libClose').addEventListener('click', () => setDrawer(false));
scrim.addEventListener('click', () => setDrawer(false));
document.addEventListener('keydown', e => { if (e.key === 'Escape' && drawer.classList.contains('open') && !renaming) setDrawer(false); });
$('libNew').addEventListener('click', () => { open(library.create()); sync?.schedule(500); setDrawer(false); });


function summary(rec) {
  const d = sanitize({ ...rec.data, name: rec.name });
  if (!d) return '';
  const r = compute(d);
  return `${Math.round(r.brimVol)} ml · ${Math.round(rawClay(d, r).total)} g clay`;
}

function renderLibrary() {
  if (!drawer.classList.contains('open')) return;
  const items = library.list();
  $('libList').innerHTML = items.map(rec => {
    const on = rec.id === openId;
    const name = renaming === rec.id
      ? `<input class="lib-rename" data-rename="${rec.id}" value="${esc(rec.name)}" aria-label="New name">`
      : `<button class="lib-open" data-open="${rec.id}">${esc(rec.name)}</button>`;
    return `<li class="${on ? 'on' : ''}">
      ${name}
      <div class="lib-meta">${summary(rec)} · ${dateFmt.format(parseTs(rec.updatedAt))}${rec.dirty && sync && library.owner ? ' · not synced yet' : ''}</div>
      <div class="lib-actions">
        <button class="link" data-act="rename" data-id="${rec.id}">Rename</button>
        <button class="link" data-act="dup" data-id="${rec.id}">Duplicate</button>
        <button class="link danger" data-act="del" data-id="${rec.id}">${confirmDelete === rec.id ? 'Tap again to delete' : 'Delete'}</button>
      </div>
    </li>`;
  }).join('');
  const inp = $('libList').querySelector('[data-rename]');
  if (inp) { inp.focus(); inp.select(); }
}

$('libList').addEventListener('click', e => {
  const o = e.target.closest('[data-open]');
  if (o) { confirmDelete = null; open(o.dataset.open); setDrawer(false); return; }
  const b = e.target.closest('[data-act]');
  if (!b) return;
  const id = b.dataset.id;
  if (b.dataset.act !== 'del') confirmDelete = null;
  if (b.dataset.act === 'rename') { renaming = id; renderLibrary(); }
  else if (b.dataset.act === 'dup') { open(library.duplicate(id)); sync?.schedule(500); }
  else if (b.dataset.act === 'del') {
    if (confirmDelete !== id) { confirmDelete = id; renderLibrary(); return; }
    confirmDelete = null;
    library.remove(id);
    sync?.schedule(500);
    if (id === openId) openSomething();
    if (!library.list().length) open(library.create());
    renderLibrary();
  }
});
function finishRename(input, save) {
  if (!input || renaming !== input.dataset.rename) return;
  const id = renaming;
  renaming = null;
  if (save) {
    library.rename(id, input.value);
    if (id === openId) editor.load(library.design(id), { keepSelection: true });
    sync?.schedule(500);
  }
  renderLibrary();
}
$('libList').addEventListener('keydown', e => {
  const inp = e.target.closest('[data-rename]');
  if (!inp) return;
  if (e.key === 'Enter') finishRename(inp, true);
  if (e.key === 'Escape') { e.stopPropagation(); finishRename(inp, false); }
});
$('libList').addEventListener('focusout', e => { const inp = e.target.closest('[data-rename]'); if (inp) finishRename(inp, true); });

// ---------- .pot.json files ----------

$('exportBtn').addEventListener('click', () => {
  const d = stripPrefs(editor.design());
  const blob = new Blob([JSON.stringify(toPotFile(d), null, 2)], { type: 'application/json' });
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = `${(d.name || 'pot').replace(/[^\w\- ]+/g, '').trim() || 'pot'}.pot.json`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
});
$('importBtn').addEventListener('click', () => $('fileInput').click());
$('fileInput').addEventListener('change', async e => {
  const files = [...e.target.files];
  e.target.value = '';
  let last = null, bad = 0;
  for (const f of files) {
    try {
      const s = sanitize(JSON.parse(await f.text()));
      if (!s) throw new Error();
      last = library.create(s);
    } catch { bad++; }
  }
  if (last) { open(last); sync?.schedule(500); }
  if (bad) toast(bad === 1 ? 'That file doesn’t look like a saved pot design.' : `${bad} files didn’t look like saved pot designs.`);
});

let toastTimer = null;
function toast(msg) {
  const t = $('toast');
  t.textContent = msg;
  t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.hidden = true; }, 4000);
}

window.__pottery = { compute, library, editor };
