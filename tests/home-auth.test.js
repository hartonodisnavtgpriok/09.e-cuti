const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const root = path.join(__dirname, '..');
const source = fs.readFileSync(path.join(root, 'App.js'), 'utf8');
const html = fs.readFileSync(path.join(root, 'index.html'), 'utf8');

function extract(startText, endText) {
  const start = source.indexOf(startText);
  const end = source.indexOf(endText, start);
  assert.ok(start !== -1 && end !== -1);
  return source.slice(start, end);
}

test('Supabase SDK loads before the application initializes its client', () => {
  const sdkScript = '<script src="js/supabase.js"></script>';
  const appScript = '<script src="App.js"></script>';

  assert.ok(html.indexOf(sdkScript) !== -1);
  assert.ok(html.indexOf(sdkScript) < html.indexOf(appScript));
});

test('home authentication actions follow session and restoration state', () => {
  const ids = ['home-auth-loading', 'home-btn-login', 'home-btn-signup', 'home-btn-logout'];
  const hidden = new Map(ids.map(id => [id, true]));
  for (const id of ids) assert.match(html, new RegExp(`id="${id}"`));
  const context = {
    currentUser: null, pendingProfileUser: null, pendingPasswordUser: null, authRestoring: true,
    document: { getElementById: id => ({ classList: { toggle: (name, value) => hidden.set(id, value) } }) },
  };
  vm.createContext(context);
  vm.runInContext(extract('  function updateHomeAuthControls()', '  function showView(v)'), context);

  function visible() { return ids.filter(id => !hidden.get(id)); }
  context.updateHomeAuthControls();
  assert.deepEqual(visible(), ['home-auth-loading']);
  context.authRestoring = false;
  context.updateHomeAuthControls();
  assert.deepEqual(visible(), ['home-btn-login', 'home-btn-signup']);
  for (const state of ['currentUser', 'pendingProfileUser', 'pendingPasswordUser']) {
    context[state] = { uid: 'user' };
    context.updateHomeAuthControls();
    assert.deepEqual(visible(), ['home-btn-logout']);
    context[state] = null;
  }
  context.updateHomeAuthControls();
  assert.deepEqual(visible(), ['home-btn-login', 'home-btn-signup']);
});

test('home Login and Sign Up choose the matching authentication form', () => {
  const homeButtons = [...html.matchAll(/<button[^>]+id="home-btn-(login|signup)"[^>]*>/g)];
  assert.equal(homeButtons.length, 2);
  for (const [, kind] of homeButtons) {
    const tag = homeButtons.find(match => match[1] === kind)[0];
    assert.match(tag, /data-view="login"/);
    assert.match(tag, new RegExp(`data-auth-tab="${kind}"`));
  }
  let handler;
  const events = [];
  const context = {
    document: { addEventListener: (name, callback) => { handler = callback; } },
    activeUser: () => null,
    setAuthTab: tab => events.push(['tab', tab]),
    showView: view => events.push(['view', view]),
  };
  vm.createContext(context);
  vm.runInContext(extract("  document.addEventListener('click', function (e) {\n    var b = e.target.closest('.nav-btn, .go-btn');", "  document.querySelectorAll('.collapsible-panel-toggle')"), context);
  for (const tab of ['login', 'signup']) {
    events.length = 0;
    handler({ target: { closest: () => ({ dataset: { view: 'login', authTab: tab }, classList: { contains: () => true } }) } });
    assert.deepEqual(events, [['tab', tab], ['view', 'login']]);
  }
});

test('session restoration keeps actions hidden until the user is resolved', async () => {
  let onAuthChange;
  let finish;
  let updateCount = 0;
  const pending = new Promise(resolve => { finish = resolve; });
  const context = {
    supabaseClient: { auth: { onAuthStateChange: callback => { onAuthChange = callback; } } },
    authRestored: false,
    authRestoring: true,
    setTimeout: callback => callback(),
    finishLogin: () => pending,
    updateHomeAuthControls: () => { updateCount++; },
  };
  vm.createContext(context);
  vm.runInContext(extract('  /* Pulihkan sesi setelah halaman dimuat ulang. */', '  /* ---------- Timeline pengajuan terakhir ---------- */'), context);
  onAuthChange('INITIAL_SESSION', { user: { id: 'test-user' } });
  assert.equal(context.authRestoring, true);
  assert.equal(updateCount, 0);
  finish(true);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(context.authRestoring, false);
  assert.equal(updateCount, 1);
});

test('session restoration reveals sign-in actions when no session exists', () => {
  let onAuthChange;
  let updateCount = 0;
  const context = {
    supabaseClient: { auth: { onAuthStateChange: callback => { onAuthChange = callback; } } },
    authRestored: false,
    authRestoring: true,
    updateHomeAuthControls: () => { updateCount++; },
  };
  vm.createContext(context);
  vm.runInContext(extract('  /* Pulihkan sesi setelah halaman dimuat ulang. */', '  /* ---------- Timeline pengajuan terakhir ---------- */'), context);
  onAuthChange('INITIAL_SESSION', null);
  assert.equal(context.authRestoring, false);
  assert.equal(updateCount, 1);
});
