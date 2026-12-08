import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

// Run the real auth, API, polling and event handlers with controlled network replies.
// Rendering match tables and metric charts is covered elsewhere; this harness tracks their visibility.
const source = readFileSync(new URL('../src/admin-page/admin-page.js', import.meta.url), 'utf8');
const page = source.slice(0, source.lastIndexOf('\nshowView();'));
const html = readFileSync(new URL('../src/admin-page/index.html', import.meta.url), 'utf8');
const authenticated = (overrides = {}) => ({
  githubEnabled: true, tokenEnabled: true, authenticated: true,
  method: 'github', user: { id: '1234', login: 'xiln630' }, csrfToken: 'session-csrf', ...overrides,
});
const signedOut = (overrides = {}) => authenticated({ authenticated: false, method: null, user: null, csrfToken: null, ...overrides });
const reply = (body, status = 200) => ({ ok: status >= 200 && status < 300, status, json: async () => body });
const deferred = () => {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
};

function harness({ session = authenticated(), fetch: fetchOverride, savedToken, search = '' } = {}) {
  const calls = [], effects = [], nodes = new Map(), stored = new Map();
  if (savedToken) stored.set('keystone-admin-token', savedToken);
  const element = id => {
    if (!nodes.has(id)) nodes.set(id, {
      hidden: true, textContent: '', value: '', dataset: {}, open: false, listeners: {}, children: [],
      classList: { remove() {}, add() {}, toggle() {} },
      replaceChildren(...children) { this.children = children; },
      close() { this.open = false; }, reset() {}, focus() { effects.push(`focus:${id}`); },
      addEventListener(name, listener) { this.listeners[name] = listener; },
      querySelectorAll() { return []; },
      click() { return this.listeners.click?.({ preventDefault() {} }); },
    });
    return nodes.get(id);
  };
  const context = vm.createContext({
    URLSearchParams, navigator: { language: 'en' },
    location: { pathname: '/admin', search, hash: '#rooms' },
    history: { replaceState(...args) { effects.push({ replaceState: args[2] }); } },
    localStorage: { getItem: key => stored.get(key) ?? null, setItem: (key, value) => stored.set(key, value), removeItem: key => stored.delete(key) },
    document: { getElementById: element, querySelectorAll: () => [], documentElement: {} },
    window: { addEventListener() {} },
    clearTimeout() {}, setTimeout() { effects.push('schedule'); return 1; },
    fetch: async (path, options) => {
      calls.push({ path, options });
      const custom = await fetchOverride?.(path, options);
      if (custom !== undefined) return custom;
      if (path === '/admin/auth/session') return reply(session);
      if (path === '/admin/auth/logout') return reply(null, 204);
      if (path === '/admin/api/state') return reply({ rooms: [] });
      if (path.startsWith('/admin/api/events')) return reply({ events: [] });
      return reply({});
    },
    effects,
  });
  vm.runInContext(page + '\nrender = () => effects.push("render");\nshowMetricCharts = () => {};', context);
  return {
    context, nodes, stored, calls, effects, element,
    run: code => vm.runInContext(code, context),
    start: () => vm.runInContext('bootstrapAuth(takeLoginError())', context),
  };
}

test('the primary sign-in is a same-origin GitHub link and token entry starts hidden', () => {
  assert.match(html, /<a id="github-signin"[^>]*href="\/admin\/auth\/github"/);
  assert.match(html, /<div id="token-panel" hidden>/);
  assert.doesNotMatch(html, /on(?:click|submit)=/);
});

test('a restored GitHub session polls with cookies, renders its login as text and discards an old saved token', async () => {
  const h = harness({ savedToken: 'obsolete-token', session: authenticated({ user: { id: '1234', login: '<img onerror=alert(1)>' } }) });
  await h.start();
  assert.equal(h.run('hasAuthentication()'), true);
  assert.equal(h.run('token'), null);
  assert.equal(h.stored.has('keystone-admin-token'), false);
  assert.equal(h.element('signed-in-user').textContent, 'GitHub: <img onerror=alert(1)>');
  assert.equal(h.element('login-panel').hidden, true);
  assert.equal(h.element('dashboard').hidden, false);
  assert.equal(h.element('tabs').hidden, false);
  assert.ok(h.effects.includes('schedule'), 'cookie authentication must keep polling');
  for (const { path, options } of h.calls) {
    assert.equal(options.credentials, 'same-origin', path);
    assert.equal(options.cache, 'no-store', path);
    assert.equal(options.headers?.Authorization, undefined, path);
    assert.equal(options.headers?.['X-CSRF-Token'], undefined, 'reads need no CSRF header');
  }
  assert.deepEqual([...h.stored], [], 'OAuth identity and CSRF must remain in memory');
});

test('session API writes send CSRF and JSON with cookies, without bearer credentials', async () => {
  const h = harness();
  await h.start();
  await h.run('api("POST", "/admin/api/config", { ghostsEnabled: true })');
  const { options } = h.calls.at(-1);
  assert.equal(options.headers.Authorization, undefined);
  assert.equal(options.headers['X-CSRF-Token'], 'session-csrf');
  assert.equal(options.headers['Content-Type'], 'application/json');
  assert.equal(options.credentials, 'same-origin');
  assert.equal(options.body, '{"ghostsEnabled":true}');
});

test('a token-only server can restore the legacy token and sends it only as bearer authentication', async () => {
  const h = harness({ session: signedOut({ githubEnabled: false }), savedToken: 'legacy-token' });
  await h.start();
  await h.run('api("POST", "/admin/api/config", {})');
  assert.equal(h.run('authMethod'), 'token');
  assert.equal(h.calls.at(-1).options.headers.Authorization, 'Bearer legacy-token');
  assert.equal(h.calls.at(-1).options.headers['X-CSRF-Token'], undefined);
  assert.equal(h.element('github-login').hidden, true);
});

for (const outage of ['offline', 'HTTP 503']) {
  test(`token sign-out forgets the token locally when the server is ${outage} and allows a new login`, async () => {
    let unavailable = false;
    const h = harness({ session: signedOut({ githubEnabled: false }), savedToken: 'legacy-token', fetch: () => {
      if (!unavailable) return;
      if (outage === 'offline') throw new Error('offline');
      return reply({}, 503);
    } });
    await h.start();
    assert.equal(h.element('dashboard').hidden, false);
    h.element('token-input').value = 'unsubmitted-token';
    unavailable = true;
    const before = h.calls.length;
    await h.element('forget-token').click();
    assert.equal(h.calls.length, before, 'forgetting a browser token needs no server request');
    assert.equal(h.run('token'), null);
    assert.equal(h.run('authMethod'), null);
    assert.equal(h.run('logoutCredentials'), null);
    assert.equal(h.run('logoutPending'), false);
    assert.equal(h.stored.has('keystone-admin-token'), false);
    assert.equal(h.element('token-input').value, '');
    assert.equal(h.run('lastState'), null);
    assert.equal(h.run('lastEvents'), null);
    assert.equal(h.element('dashboard').hidden, true);
    assert.equal(h.run('authMessage'), 'signedOut');
    assert.equal(h.element('logout-retry').hidden, true);
    assert.equal(h.element('token-panel').hidden, false);

    unavailable = false;
    h.element('token-input').value = 'replacement-token';
    h.element('token-form').listeners.submit({ preventDefault() {} });
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(h.run('authMethod'), 'token');
    assert.equal(h.stored.get('keystone-admin-token'), 'replacement-token');
    assert.equal(h.element('dashboard').hidden, false);
    assert.equal(h.calls.filter(call => call.path === '/admin/auth/logout').length, 0);
    assert.ok(h.calls.slice(before).every(call => call.options.headers.Authorization === 'Bearer replacement-token'));
  });
}

for (const error of ['invalid_state', 'denied', 'not_allowed', 'failed', '<script>unknown</script>']) {
  test(`callback error ${error} has a fixed message and is removed from the URL`, async () => {
    const h = harness({ session: signedOut(), search: `?keep=yes&login_error=${encodeURIComponent(error)}` });
    await h.start();
    assert.equal(h.run('authMessage'), `login.${error.startsWith('<') ? 'failed' : error}`);
    assert.equal(h.element('github-login').hidden, false);
    assert.equal(h.element('token-panel').hidden, true);
    assert.deepEqual(h.effects.find(effect => effect.replaceState), { replaceState: '/admin?keep=yes#rooms' });
    assert.doesNotMatch(h.element('login-message').textContent, /<script>/);
    h.run('language = "zh"; showAuthentication()');
    assert.match(h.element('login-message').textContent, /[\u4e00-\u9fff]/);
  });
}

test('unavailable or disabled authentication does not expose a token prompt or the dashboard', async () => {
  const unavailable = harness({ fetch: path => { if (path === '/admin/auth/session') throw new Error('network down'); } });
  await unavailable.start();
  assert.equal(unavailable.run('authMessage'), 'authUnavailable');
  assert.equal(unavailable.element('auth-retry').hidden, false);
  assert.equal(unavailable.element('token-panel').hidden, true);
  const disabled = harness({ session: signedOut({ githubEnabled: false, tokenEnabled: false }) });
  await disabled.start();
  assert.equal(disabled.run('authMessage'), 'adminDisabled');
  assert.equal(disabled.element('github-login').hidden, true);
  assert.equal(disabled.element('token-panel').hidden, true);
  assert.equal(disabled.element('dashboard').hidden, true);
});

test('sign-out clears sensitive UI immediately and ignores a late poll body', async () => {
  const held = deferred();
  let hold = false;
  const h = harness({ fetch: path => path === '/admin/api/state' && hold ? held.promise : undefined });
  await h.start();
  hold = true;
  const polling = h.run('poll()');
  await h.element('forget-token').click();
  assert.equal(h.element('dashboard').hidden, true);
  assert.equal(h.element('signed-in-user').textContent, '');
  assert.equal(h.run('csrfToken'), null);
  assert.equal(h.run('authMessage'), 'signedOut');
  const before = [...h.effects];
  held.resolve(reply({ rooms: [{ roomId: 'late', inviteCode: 'SECRET' }] }));
  await polling;
  assert.deepEqual(h.effects, before);
  assert.equal(h.run('lastState'), null);
  const logout = h.calls.find(call => call.path === '/admin/auth/logout');
  assert.equal(logout.options.headers['X-CSRF-Token'], 'session-csrf');
  assert.equal(logout.options.credentials, 'same-origin');
});

test('failed sign-out stays visible and retryable while sign-in and restoration are blocked', async () => {
  let attempts = 0;
  const h = harness({ fetch: path => {
    if (path === '/admin/auth/logout' && ++attempts === 1) throw new Error('offline');
  } });
  await h.start();
  await h.element('forget-token').click();
  assert.equal(h.run('authMessage'), 'logoutFailed');
  assert.equal(h.element('dashboard').hidden, true);
  assert.equal(h.element('github-login').hidden, true);
  assert.equal(h.element('logout-retry').hidden, false);
  const before = h.calls.length;
  await h.run('bootstrapAuth()');
  assert.equal(h.calls.length, before, 'bootstrap cannot restore a session awaiting revocation');
  let cancelled = false;
  h.context.loginEvent = { preventDefault() { cancelled = true; } };
  h.run('beginGitHubLogin(loginEvent)');
  assert.equal(cancelled, true);
  await h.element('logout-retry').click();
  assert.equal(attempts, 2);
  assert.equal(h.run('authMessage'), 'signedOut');
  assert.equal(h.element('github-login').hidden, false);
  assert.equal(h.run('logoutCredentials'), null);
});

test('pending sign-out clears the dashboard immediately, blocks sign-in and submits only once', async () => {
  const held = deferred();
  const h = harness({ fetch: path => path === '/admin/auth/logout' ? held.promise : undefined });
  await h.start();
  const loggingOut = h.element('forget-token').click();
  assert.equal(h.element('dashboard').hidden, true);
  assert.equal(h.element('signed-in-user').textContent, '');
  assert.equal(h.element('github-login').hidden, true);
  assert.equal(h.element('logout-retry').hidden, true);
  assert.equal(h.run('authMessage'), 'signingOut');
  await h.run('signOut()');
  await h.run('bootstrapAuth()');
  assert.equal(h.calls.filter(call => call.path === '/admin/auth/logout').length, 1);
  held.resolve(reply(null, 204));
  await loggingOut;
  assert.equal(h.run('authMessage'), 'signedOut');
  assert.equal(h.element('github-login').hidden, false);
});

test('sign-out refreshes a rotated CSRF token without restoring the dashboard', async () => {
  let attempts = 0;
  const h = harness({ session: authenticated({ csrfToken: 'new-csrf' }), fetch: path => {
    if (path === '/admin/auth/logout') return reply(null, ++attempts === 1 ? 403 : 204);
  } });
  await h.start();
  h.run('csrfToken = "old-csrf"');
  await h.run('signOut()');
  assert.equal(h.run('authMessage'), 'signedOut');
  assert.equal(h.element('dashboard').hidden, true);
  assert.deepEqual(h.calls.filter(call => call.path === '/admin/auth/logout').map(call => call.options.headers['X-CSRF-Token']), ['old-csrf', 'new-csrf']);
  assert.equal(h.effects.filter(effect => effect === 'render').length, 1);
});

test('an earlier bootstrap cannot restore a session or polling after sign-out', async () => {
  const held = deferred();
  const h = harness({ fetch: path => path === '/admin/auth/session' ? held.promise : undefined });
  const bootstrapping = h.start();
  await h.run('signOut()');
  const before = h.calls.length;
  held.resolve(reply(authenticated()));
  await bootstrapping;
  assert.equal(h.calls.length, before);
  assert.equal(h.run('hasAuthentication()'), false);
  assert.equal(h.run('authMessage'), 'signedOut');
  assert.equal(h.element('dashboard').hidden, true);
});

test('a superseded bootstrap cannot overwrite a newer signed-in session', async () => {
  const held = deferred();
  let reads = 0;
  const h = harness({ fetch: path => path === '/admin/auth/session' && ++reads === 1 ? held.promise : undefined });
  const old = h.start();
  await h.run('bootstrapAuth()');
  const before = [...h.effects];
  held.resolve(reply(signedOut()));
  await old;
  assert.equal(h.run('githubUser.login'), 'xiln630');
  assert.equal(h.element('dashboard').hidden, false);
  assert.deepEqual(h.effects, before);
});

for (const status of [401, 403]) {
  test(`HTTP ${status} clears a GitHub session and offers sign-in safely`, async () => {
    let expired = false;
    const h = harness({ fetch: path => expired && path === '/admin/api/state' ? reply({}, status) : undefined });
    await h.start();
    expired = true;
    await h.run('poll()');
    assert.equal(h.run('hasAuthentication()'), false);
    assert.equal(h.run('authMessage'), 'sessionExpired');
    assert.equal(h.element('dashboard').hidden, true);
    assert.equal(h.element('github-login').hidden, false);
    assert.equal(h.element('token-panel').hidden, true);
  });
}

test('starting GitHub navigation invalidates an older authenticated API response', async () => {
  const held = deferred();
  let hold = false;
  const h = harness({ fetch: path => hold && path === '/admin/api/state' ? held.promise : undefined });
  await h.start();
  hold = true;
  const polling = h.run('poll()');
  let cancelled = false;
  h.context.loginEvent = { preventDefault() { cancelled = true; } };
  h.run('beginGitHubLogin(loginEvent)');
  assert.equal(cancelled, false, 'the real link must navigate normally');
  const before = [...h.effects];
  held.resolve(reply({ rooms: [] }));
  await polling;
  assert.deepEqual(h.effects, before);
  assert.equal(h.run('lastState'), null);
  assert.equal(h.run('authMessage'), 'signingIn');
});
