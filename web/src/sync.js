import { parseTs } from './time.js';

// Two-way sync between the local library and the Supabase `designs` table.
// Push local changes first, then pull everything changed on the server since the
// last pull. Conflicts go to the newest edit: the database ignores an upload that is
// older than what it has (see supabase/migrations), and applyRemote ignores a
// download that is older than the local copy.

const PULL_OVERLAP_MS = 5 * 60 * 1000; // re-read a little, in case of slow commits
const PAGE = 500;

export function createSync({ supabase, library, onStatus = () => {} }) {
  let running = null, again = false, timer = null, user = null;

  function setStatus(status, detail) { onStatus({ status, detail, user }); }

  async function push() {
    const pending = library.pending();
    if (!pending.length) return;
    const rows = pending.map(d => ({
      id: d.id, name: d.name, data: d.data, updated_at: d.updatedAt, deleted_at: d.deletedAt,
    }));
    for (let i = 0; i < rows.length; i += PAGE) {
      const { error } = await supabase.from('designs').upsert(rows.slice(i, i + PAGE), { onConflict: 'id' });
      if (error) throw error;
    }
    pending.forEach(d => library.markClean(d.id, d.updatedAt));
  }

  async function pull() {
    let since = library.cursor ? new Date(parseTs(library.cursor) - PULL_OVERLAP_MS).toISOString() : null;
    let cursor = library.cursor;
    for (;;) {
      let q = supabase.from('designs')
        .select('id,name,data,updated_at,deleted_at,server_updated_at')
        .order('server_updated_at', { ascending: true })
        .order('id', { ascending: true })
        .limit(PAGE);
      if (since) q = q.gte('server_updated_at', since);
      const { data, error } = await q;
      if (error) throw error;
      if (!data.length) break;
      const last = data[data.length - 1].server_updated_at;
      if (!cursor || parseTs(last) > parseTs(cursor)) cursor = last;
      library.applyRemote(data, cursor);
      if (data.length < PAGE) break;
      if (since === last) break; // a whole page with the same timestamp: stop rather than loop
      since = last;
    }
  }

  async function run() {
    if (!user) return;
    if (globalThis.navigator?.onLine === false) { setStatus('offline'); return; }
    setStatus('syncing');
    try {
      await push();
      await pull();
      setStatus('synced');
    } catch (e) {
      console.warn('sync failed', e);
      setStatus('error', e.message || String(e));
    }
  }

  async function syncNow() {
    if (running) { again = true; return running; }
    running = (async () => {
      do { again = false; await run(); } while (again);
    })();
    try { await running; } finally { running = null; }
  }

  return {
    syncNow,
    // Debounced: called after every local edit.
    schedule(delay = 2000) {
      clearTimeout(timer);
      timer = setTimeout(syncNow, delay);
    },
    signedOut() {
      user = null;
      clearTimeout(timer);
      library.signOut();
      setStatus('signed-out');
    },
    setUser(u) {
      user = u;
      if (u) { library.adopt(u.id); syncNow(); }
      else setStatus('signed-out');
    },
  };
}
