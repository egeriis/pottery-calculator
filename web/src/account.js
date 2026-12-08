// Sign-in with email and password, and the account dialog.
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

  let user = null, status = { status: 'signed-out' };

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
      $('acctEmail').textContent = user?.email || 'Signed in';
      $('acctStatus').textContent = status.detail ? `${label[status.status]}: ${status.detail}` : label[status.status] || '';
    }
  }

  btn.addEventListener('click', () => { if (!user) setMode('signin'); show(user ? 'account' : 'signin'); dlg.showModal(); });
  $('authClose').addEventListener('click', () => dlg.close());
  dlg.addEventListener('click', e => { if (e.target === dlg) dlg.close(); });

  let mode = 'signin'; // or 'signup'
  function setMode(m) {
    mode = m;
    $('authTitle').textContent = m === 'signup' ? 'Create an account' : 'Sign in';
    $('pwSubmit').textContent = m === 'signup' ? 'Create account' : 'Sign in';
    $('pwInput').autocomplete = m === 'signup' ? 'new-password' : 'current-password';
    $('modeToggle').textContent = m === 'signup' ? 'Already have an account? Sign in' : 'New here? Create an account';
    $('forgotBtn').hidden = m === 'signup';
    $('authMsg').textContent = '';
  }
  function info(title, text) {
    $('infoTitle').textContent = title;
    $('infoText').textContent = text;
    show('info');
  }
  $('modeToggle').addEventListener('click', () => setMode(mode === 'signup' ? 'signin' : 'signup'));
  $('infoBack').addEventListener('click', () => { setMode('signin'); show('signin'); });

  $('pwForm').addEventListener('submit', async e => {
    e.preventDefault();
    const email = $('emailInput').value.trim(), password = $('pwInput').value;
    $('pwSubmit').disabled = true;
    const { data, error } = mode === 'signup'
      ? await supabase.auth.signUp({ email, password, options: { emailRedirectTo: location.origin } })
      : await supabase.auth.signInWithPassword({ email, password });
    $('pwSubmit').disabled = false;
    if (error) return show('signin', error.message);
    $('pwInput').value = '';
    if (mode === 'signup' && !data.session) {
      return info('Confirm your email', `We sent a link to ${email}. Open it, then sign in here or in the iPhone app.`);
    }
    dlg.close();
  });

  $('forgotBtn').addEventListener('click', async () => {
    const email = $('emailInput').value.trim();
    if (!email) return show('signin', 'Type your email first, then choose “Forgot your password?”.');
    const { error } = await supabase.auth.resetPasswordForEmail(email, { redirectTo: location.origin });
    if (error) return show('signin', error.message);
    info('Check your email', `If ${email} has an account, we sent it a link to choose a new password.`);
  });

  // The reset link brings people back here, signed in, to pick a new password.
  $('newPwForm').addEventListener('submit', async e => {
    e.preventDefault();
    $('newPwSave').disabled = true;
    const { error } = await supabase.auth.updateUser({ password: $('newPwInput').value });
    $('newPwSave').disabled = false;
    if (error) return show('newpw', error.message);
    $('newPwInput').value = '';
    dlg.close();
  });

  $('syncNow').addEventListener('click', async () => { await sync.syncNow(); show('account'); });
  $('signOut').addEventListener('click', async () => {
    await sync.syncNow(); // upload anything still waiting before the local copy goes
    await supabase.auth.signOut();
    dlg.close();
  });

  supabase.auth.onAuthStateChange((event, session) => {
    if (event === 'PASSWORD_RECOVERY') setTimeout(() => { show('newpw'); if (!dlg.open) dlg.showModal(); }, 0);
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
