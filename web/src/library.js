// The design library, kept in localStorage so it works signed out and offline.
// Each record: { id, name, data, updatedAt, deletedAt, dirty }
//   data      the design without its name, as toPotFile() writes it (version 2 for one pot,
//             version 3 with a layers list for several)
//   updatedAt ISO time of the last edit on any device; the newest edit wins a conflict
//   deletedAt ISO time it was deleted (kept as a tombstone so the delete syncs), or null
//   dirty     true while the change still has to be uploaded
import { DEFAULT_DESIGN, sanitize, toPotFile } from './geometry.js';
import { parseTs } from './time.js';

const KEY = 'pottery-library-v1';
const LEGACY_KEY = 'pottery-planner-v1'; // the single design the original app kept

const uuid = () => crypto.randomUUID();
const ms = parseTs;

function toData(design) {
  const { name, ...data } = toPotFile(design);
  return data;
}
export function recordToDesign(rec) {
  return sanitize({ ...rec.data, name: rec.name });
}

export function createLibrary() {
  let db = read();
  const subs = new Set();
  let lastStamp = 0;

  function read() {
    try {
      const v = JSON.parse(localStorage.getItem(KEY));
      if (v && Array.isArray(v.designs)) return v;
    } catch {}
    return { designs: [], cursor: null, owner: null, openId: null };
  }
  function write(origin = 'local') {
    try { localStorage.setItem(KEY, JSON.stringify(db)); } catch {}
    subs.forEach(fn => fn(origin));
  }
  // Strictly increasing edit times, so two quick edits never tie.
  function stamp() {
    lastStamp = Math.max(Date.now(), lastStamp + 1);
    return new Date(lastStamp).toISOString();
  }
  const find = id => db.designs.find(d => d.id === id);

  // Bring over the design the original single-design app had in this browser.
  function migrateLegacy() {
    try {
      const raw = localStorage.getItem(LEGACY_KEY);
      if (!raw) return;
      const s = sanitize(JSON.parse(raw));
      if (s) create(s);
      localStorage.removeItem(LEGACY_KEY);
    } catch {}
  }

  function create(design = DEFAULT_DESIGN) {
    const s = sanitize(design) || sanitize(DEFAULT_DESIGN);
    const rec = { id: uuid(), name: s.name, data: toData(s), updatedAt: stamp(), deletedAt: null, dirty: true };
    db.designs.push(rec);
    write();
    return rec.id;
  }

  return {
    subscribe(fn) { subs.add(fn); return () => subs.delete(fn); },
    list: () => db.designs.filter(d => !d.deletedAt).sort((a, b) => ms(b.updatedAt) - ms(a.updatedAt)),
    get: id => { const d = find(id); return d && !d.deletedAt ? d : null; },
    design: id => { const d = find(id); return d && !d.deletedAt ? recordToDesign(d) : null; },
    create,
    migrateLegacy,

    // Store an edit. Does nothing when the design didn't actually change.
    update(id, design) {
      const d = find(id);
      if (!d || d.deletedAt) return;
      const s = sanitize(design);
      if (!s) return;
      const data = toData(s);
      if (d.name === s.name && JSON.stringify(d.data) === JSON.stringify(data)) return;
      Object.assign(d, { name: s.name, data, updatedAt: stamp(), dirty: true });
      write();
    },
    rename(id, name) {
      const d = this.design(id);
      if (d) this.update(id, { ...d, name: name.trim() || DEFAULT_DESIGN.name });
    },
    duplicate(id) {
      const d = this.design(id);
      return d ? create({ ...d, name: `${d.name} copy` }) : null;
    },
    remove(id) {
      const d = find(id);
      if (!d || d.deletedAt) return;
      Object.assign(d, { deletedAt: stamp(), updatedAt: stamp(), dirty: true });
      write();
    },

    get openId() { return db.openId; },
    set openId(id) { db.openId = id; try { localStorage.setItem(KEY, JSON.stringify(db)); } catch {} },

    // ----- used by sync -----
    get owner() { return db.owner; },
    get cursor() { return db.cursor; },
    // A different account signed in on this device: start over from the server copy,
    // except designs made while signed out, which this account adopts.
    adopt(owner) {
      if (db.owner && db.owner !== owner) {
        db.designs = [];
        db.cursor = null;
      }
      db.owner = owner;
      write('remote');
    },
    // Signing out leaves nothing of the account behind on this device.
    signOut() {
      db = { designs: [], cursor: null, owner: null, openId: null };
      write('remote');
    },
    pending: () => db.designs.filter(d => d.dirty).map(d => ({ ...d })),
    markClean(id, updatedAt) {
      const d = find(id);
      if (d && d.updatedAt === updatedAt) { d.dirty = false; write('sync'); }
    },
    // Merge rows from the server: the newer edit wins, by updatedAt.
    applyRemote(rows, cursor) {
      const changed = [];
      for (const r of rows) {
        const d = find(r.id);
        if (d && ms(d.updatedAt) >= ms(r.updated_at)) continue;
        const rec = { id: r.id, name: r.name, data: r.data, updatedAt: r.updated_at, deletedAt: r.deleted_at, dirty: false };
        if (d) Object.assign(d, rec); else db.designs.push(rec);
        changed.push(r.id);
      }
      if (cursor) db.cursor = cursor;
      // tombstones the server already has can go after a while
      const cutoff = Date.now() - 90 * 864e5;
      db.designs = db.designs.filter(d => !(d.deletedAt && !d.dirty && ms(d.deletedAt) < cutoff));
      write(changed.length ? 'remote' : 'sync');
      return changed;
    },
  };
}
