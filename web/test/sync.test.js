import { test } from 'node:test';
import assert from 'node:assert/strict';

// Two "devices" with their own localStorage, syncing through a fake designs table
// that behaves like the real one (newest edit wins, server_updated_at on each write).
function fakeServer() {
  const rows = new Map();
  let tick = Date.parse('2026-12-08T00:00:00Z');
  const api = {
    rows,
    offline: false,
    from() {
      return {
        async upsert(list) {
          if (api.offline) return { error: new Error('offline') };
          for (const r of list) {
            const old = rows.get(r.id);
            if (old && Date.parse(r.updated_at) < Date.parse(old.updated_at)) continue;
            rows.set(r.id, { ...structuredClone(r), server_updated_at: new Date(++tick).toISOString().replace('Z', '123+00:00') });
          }
          return { error: null };
        },
        select() {
          const q = { since: null, n: 1e9 };
          const b = {
            order() { return b; }, limit(n) { q.n = n; return b; },
            gte(_c, v) { q.since = v; return b; },
            then(res, rej) {
              if (api.offline) return Promise.resolve({ data: null, error: new Error('offline') }).then(res, rej);
              const t = s => Date.parse(s.replace(/(\.\d{3})\d+/, '$1'));
              const data = [...rows.values()]
                .filter(r => !q.since || t(r.server_updated_at) >= t(q.since))
                .sort((a, b) => t(a.server_updated_at) - t(b.server_updated_at))
                .slice(0, q.n).map(r => structuredClone(r));
              return Promise.resolve({ data, error: null }).then(res, rej);
            },
          };
          return b;
        },
      };
    },
  };
  return api;
}

async function device(server) {
  const store = new Map();
  globalThis.localStorage = { getItem: k => store.get(k) ?? null, setItem: (k, v) => store.set(k, String(v)), removeItem: k => store.delete(k) };
  const { createLibrary } = await import(`../src/library.js?${Math.random()}`);
  const { createSync } = await import(`../src/sync.js?${Math.random()}`);
  const lib = createLibrary();
  const mine = { getItem: k => store.get(k) ?? null, setItem: (k, v) => store.set(k, String(v)), removeItem: k => store.delete(k) };
  const sync = createSync({ supabase: server, library: lib });
  // each call runs with this device's storage
  const use = fn => async (...a) => { globalThis.localStorage = mine; return fn(...a); };
  return { lib, sync: { syncNow: use(sync.syncNow), setUser: use(sync.setUser) }, use };
}

const sleep = ms => new Promise(r => setTimeout(r, ms));

test('two devices share designs, newest edit wins, deletes sync', async () => {
  const server = fakeServer();
  const web = await device(server), phone = await device(server);
  const user = { id: 'u1' };

  const id = web.lib.create({ ...(await import('../src/geometry.js')).DEFAULT_DESIGN, name: 'Mug' });
  await web.sync.setUser(user); await web.sync.syncNow();
  await phone.sync.setUser(user); await phone.sync.syncNow();
  assert.equal(phone.lib.get(id).name, 'Mug');

  // phone edits offline, web edits later; web's newer edit wins everywhere
  server.offline = true;
  phone.lib.rename(id, 'Phone name');
  await phone.sync.syncNow();
  assert.equal(phone.lib.get(id).dirty, true);
  await sleep(5);
  server.offline = false;
  web.lib.rename(id, 'Web name');
  await web.sync.syncNow();
  await phone.sync.syncNow();
  await web.sync.syncNow();
  assert.equal(phone.lib.get(id).name, 'Web name');
  assert.equal(web.lib.get(id).name, 'Web name');
  assert.equal(server.rows.get(id).name, 'Web name');

  // duplicate on phone, delete original on web
  const copy = phone.lib.duplicate(id);
  await phone.sync.syncNow();
  web.lib.remove(id);
  await web.sync.syncNow();
  await phone.sync.syncNow();
  assert.equal(phone.lib.get(id), null);
  assert.equal(web.lib.get(copy).name, 'Web name copy');
  assert.deepEqual(phone.lib.list().map(d => d.id), web.lib.list().map(d => d.id));
});
