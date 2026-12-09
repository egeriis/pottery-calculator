import './style.css';
import { sanitize, compute, designTotals, toPotFile } from './geometry.js';
import { previewSvg } from './preview.js';
import { createEditor } from './editor.js';
import { createLibrary } from './library.js';
import { createView3d } from './view3d.js';
import { createSync } from './sync.js';
import { supabase, setupAccount } from './account.js';
import { parseTs } from './time.js';

const $ = id => document.getElementById(id);

const drawer = $('library'), scrim = $('scrim');
const isOpen = () => !drawer.hidden;
let renaming = null;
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
    paintSave();
  },
});

createView3d({
  getDesign: () => editor.design(),
  getView: () => document.querySelector('.seg[data-key="view"] button.on')?.dataset.v || 'fired',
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
const stripPrefs = d => sanitize(d);

if (sync) {
  addEventListener('focus', () => sync.syncNow());
  addEventListener('online', () => sync.syncNow());
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') sync.syncNow(); });
  setInterval(() => { if (document.visibilityState === 'visible') sync.syncNow(); }, 60_000);
}

// ---------- library panel ----------


function setDrawer(on) {
  drawer.hidden = !on;
  scrim.hidden = !on;
  drawer.setAttribute('aria-hidden', String(!on));
  if (on) renderLibrary();
}
$('libBtn').addEventListener('click', () => setDrawer(!isOpen()));
$('libClose').addEventListener('click', () => setDrawer(false));
scrim.addEventListener('click', () => setDrawer(false));
document.addEventListener('keydown', e => { if (e.key === 'Escape' && isOpen() && !renaming && !$('confirmDlg').open) setDrawer(false); });
$('libNew').addEventListener('click', () => { open(library.create()); sync?.schedule(500); setDrawer(false); });

function details(rec) {
  const d = sanitize({ ...rec.data, name: rec.name });
  if (!d) return { svg: '', text: '' };
  const t = designTotals(d);
  const text = d.layers.length > 1
    ? `${d.layers.length} layers · ${Math.round(t.clay).toLocaleString()} g clay`
    : `${Math.round(t.capacity)} ml · ${Math.round(t.clay)} g clay`;
  return { svg: previewSvg(d, t), text };
}

function renderLibrary() {
  if (!isOpen()) return;
  const items = library.list();
  $('libCount').textContent = `${items.length} design${items.length === 1 ? '' : 's'}`;
  $('libList').innerHTML = items.map(rec => {
    const on = rec.id === openId;
    const { svg, text } = details(rec);
    const name = renaming === rec.id
      ? `<input class="lib-rename" data-rename="${rec.id}" value="${esc(rec.name)}" aria-label="New name">`
      : `<button class="lib-open" data-open="${rec.id}">${esc(rec.name)}</button>`;
    return `<li class="lib-card${on ? ' on' : ''}">
      <button class="lib-thumb" data-open="${rec.id}" aria-label="Open ${esc(rec.name)}">${svg}</button>
      <div class="lib-body">
        ${name}
        <div class="lib-meta">${text}</div>
        <div class="lib-meta">${on ? '<span class="lib-badge">Open now · </span>' : ''}${dateFmt.format(parseTs(rec.updatedAt))}${rec.dirty && sync && library.owner ? ' · not synced yet' : ''}</div>
        <div class="lib-actions">
          <button class="link" data-act="rename" data-id="${rec.id}">Rename</button>
          <button class="link" data-act="dup" data-id="${rec.id}">Duplicate</button>
          <button class="link" data-act="file" data-id="${rec.id}" title="Download the design as a .pot.json file">Download</button>
          <button class="link danger" data-act="del" data-id="${rec.id}">Delete</button>
        </div>
      </div>
    </li>`;
  }).join('');
  const inp = $('libList').querySelector('[data-rename]');
  if (inp) { inp.focus(); inp.select(); }
}

$('libList').addEventListener('click', e => {
  const o = e.target.closest('[data-open]');
  if (o) { open(o.dataset.open); setDrawer(false); return; }
  const b = e.target.closest('[data-act]');
  if (!b) return;
  const id = b.dataset.id;
  if (b.dataset.act === 'rename') { renaming = id; renderLibrary(); }
  else if (b.dataset.act === 'dup') { library.duplicate(id); sync?.schedule(500); renderLibrary(); }
  else if (b.dataset.act === 'del') confirmRemove(id);
  else if (b.dataset.act === 'file') downloadFile(id);
});

// The design as a .pot.json file, the same format the iPhone app shares and the database keeps.
function downloadFile(id) {
  const d = library.design(id);
  if (!d) return;
  const blob = new Blob([JSON.stringify(toPotFile(d), null, 2)], { type: 'application/json' });
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = `${(d.name || 'pot').replace(/[^\w\- ]+/g, '').trim() || 'pot'}.pot.json`;
  document.body.append(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

function confirmRemove(id) {
  const rec = library.get(id);
  if (!rec) return;
  const dlg = $('confirmDlg');
  $('confirmTitle').textContent = `Delete “${rec.name}”?`;
  $('confirmText').textContent = sync && library.owner
    ? 'It’s removed from all your devices. This can’t be undone.'
    : 'It’s removed from your library. This can’t be undone.';
  dlg.returnValue = '';
  dlg.onclose = () => {
    if (dlg.returnValue !== 'ok') return;
    library.remove(id);
    sync?.schedule(500);
    if (id === openId) openSomething();
    if (!library.list().length) open(library.create());
    renderLibrary();
  };
  dlg.showModal();
}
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

// ---------- save ----------
// Every edit is kept in the library as you work; Save stores it right away, uploads it
// when signed in, and confirms.
let savedFlash = null;
function paintSave() {
  const b = $('saveBtn');
  b.textContent = savedFlash ? 'Saved ✓' : 'Save';
  b.classList.toggle('saved', !!savedFlash);
}
$('saveBtn').addEventListener('click', async () => {
  if (!openId) return;
  library.update(openId, stripPrefs(editor.design()));
  clearTimeout(savedFlash);
  savedFlash = setTimeout(() => { savedFlash = null; paintSave(); }, 2000);
  paintSave();
  if (sync && library.owner) {
    await sync.syncNow();
    toast(library.get(openId)?.dirty ? 'Saved on this device. It will sync when you’re back online.' : 'Saved to your library and synced.');
  } else {
    toast('Saved to your library on this device. Sign in to keep it on all your devices.');
  }
});
document.addEventListener('keydown', e => {
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 's') { e.preventDefault(); $('saveBtn').click(); }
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
