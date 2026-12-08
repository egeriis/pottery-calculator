// Sign-in (Apple or an emailed code) and the account dialog.
// Without Supabase settings the app still works, with a library kept in this browser only.
import { createClient } from '@supabase/supabase-js';

const URL = import.meta.env.VITE_SUPABASE_URL;
const KEY = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY;

export const supabase = URL && KEY
  ? createClient(URL, KEY, { auth: { flowType: 'pkce', persistSession: true, detectSessionInUrl: true } })
  : null;

const $ = id => document.getElementById(id);

export function setupAccount({ sync }) {
  const btn = $('acctBtn'), dlg = $('authDlg');
  if (!supabase) { btn.hidden = true; return; }

  let user = null, status = { status: 'signed-out' }, email = '';

  const label = {
    'signed-out': 'Sign in to sync', syncing: 'Syncing…', synced: 'Synced',
    offline: 'Offline, changes saved here', error: 'Sync problem',
  };
  function paintButton() {
    btn.dataset.state = user ? status.status : 'signed-out';
    btn.textContent = user ? (label[status.status] || 'Account') : 'Sign in';
    btn.title = user ? `${user.email || 'Signed in'} · ${status.detail || label[status.status] || ''}` : 'Sign in to keep your library on all your devices';
  }

  function show(view, msg = '') {
    dlg.querySelectorAll('[data-view]').forEach(v => { v.hidden = v.dataset.view !== view; });
    $('authMsg').textContent = msg;
    if (view === 'account') {
      $('acctEmail').textContent = user?.email || 'Signed in with Apple';
      $('acctStatus').textContent = status.detail ? `${label[status.status]}: ${status.detail}` : label[status.status] || '';
    }
  }

  btn.addEventListener('click', () => { show(user ? 'account' : 'signin'); dlg.showModal(); });
  $('authClose').addEventListener('click', () => dlg.close());
  dlg.addEventListener('click', e => { if (e.target === dlg) dlg.close(); });

  $('appleBtn').addEventListener('click', async () => {
    const { error } = await supabase.auth.signInWithOAuth({ provider: 'apple', options: { redirectTo: location.origin } });
    if (error) show('signin', error.message);
  });

  $('emailForm').addEventListener('submit', async e => {
    e.preventDefault();
    email = $('emailInput').value.trim();
    if (!email) return;
    $('emailSend').disabled = true;
    const { error } = await supabase.auth.signInWithOtp({ email, options: { emailRedirectTo: location.origin, shouldCreateUser: true } });
    $('emailSend').disabled = false;
    if (error) return show('signin', error.message);
    $('codeTo').textContent = email;
    show('code');
    $('codeInput').value = '';
    $('codeInput').focus();
  });

  $('codeForm').addEventListener('submit', async e => {
    e.preventDefault();
    const token = $('codeInput').value.replace(/\s/g, '');
    $('codeVerify').disabled = true;
    const { error } = await supabase.auth.verifyOtp({ email, token, type: 'email' });
    $('codeVerify').disabled = false;
    if (error) return show('code', error.message);
    dlg.close();
  });
  $('codeBack').addEventListener('click', () => show('signin'));

  $('syncNow').addEventListener('click', async () => { await sync.syncNow(); show('account'); });
  $('signOut').addEventListener('click', async () => {
    await sync.syncNow(); // upload anything still waiting before the local copy goes
    await supabase.auth.signOut();
    dlg.close();
  });

  supabase.auth.onAuthStateChange((event, session) => {
    const next = session?.user || null;
    if (next?.id === user?.id) return;
    const wasSignedIn = !!user;
    user = next;
    if (!user && wasSignedIn) sync.signedOut();
    // Supabase recommends not awaiting other Supabase calls inside this callback.
    setTimeout(() => sync.setUser(user), 0);
    paintButton();
  });

  return {
    onStatus(s) { status = s; paintButton(); if (dlg.open && user) show('account'); },
  };
}
