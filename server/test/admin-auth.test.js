import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import { createServer } from 'node:http';
import express from 'express';
import { createAdminAuth } from '../src/admin-auth.js';

const TOKEN = 'test emergency token';
const ID = '268293952';
const USER = { id: ID, login: 'xiln630' };
const configured = callbackUrl => ({ clientId: 'test-client', clientSecret: 'test-secret', callbackUrl, allowedUserIds: [ID] });
const cookieName = cookie => cookie.slice(0, cookie.indexOf('='));
const cookiePair = cookie => cookie.split(';')[0];

async function fixture(t, options = {}) {
  const app = express();
  app.disable('x-powered-by');
  const server = createServer(app);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => new Promise((resolve, reject) => server.close(error => error ? reject(error) : resolve())));
  const base = `http://127.0.0.1:${server.address().port}`;
  const calls = [];
  const provider = options.provider ?? (async url => Response.json(url === 'https://api.github.com/user'
    ? (options.identity ?? { id: Number(ID), login: USER.login }) : { access_token: 'provider-only-token', token_type: 'bearer' }));
  const githubFetch = async (url, init) => { calls.push({ url, ...init }); return await provider(url, init); };
  const { provider: ignored, identity, github: githubOption, ...authOptions } = options;
  const github = githubOption === false ? undefined : { ...configured(`${base}/admin/auth/github/callback`), ...githubOption };
  const auth = createAdminAuth({ token: TOKEN, github, githubFetch, ...authOptions });
  app.use('/admin/auth', auth.router);
  app.use('/admin/api', auth.authorize);
  app.get('/admin/api/state', (req, res) => res.json({ ok: true }));
  app.post('/admin/api/config', (req, res) => res.json({ changed: true }));
  const request = (path, init = {}) => fetch(`${base}${path}`, { redirect: 'manual', ...init });
  const begin = async (cookie) => {
    const response = await request('/admin/auth/github', { headers: cookie ? { Cookie: cookie } : {} });
    assert.equal(response.status, 303);
    const url = new URL(response.headers.get('location'));
    const flow = response.headers.getSetCookie().find(cookie => cookieName(cookie).endsWith('oauth'));
    return { response, url, flow, cookie: cookiePair(flow), state: url.searchParams.get('state') };
  };
  const callback = async (flow, query = { state: flow.state, code: 'one-use-provider-code' }, headers = {}) =>
    request(`/admin/auth/github/callback?${new URLSearchParams(query)}`, { headers: { Cookie: flow.cookie, ...headers } });
  const login = async () => {
    const flow = await begin();
    const response = await callback(flow);
    assert.equal(response.status, 303);
    assert.equal(response.headers.get('location'), '/admin');
    const sessionCookie = response.headers.getSetCookie().find(cookie => cookieName(cookie).endsWith('session'));
    const cookie = cookiePair(sessionCookie);
    const session = await (await request('/admin/auth/session', { headers: { Cookie: cookie } })).json();
    return { cookie, session, sessionCookie, response, flow };
  };
  return { base, calls, request, begin, callback, login };
}

async function expectJson(response, status, body) {
  assert.equal(response.status, status);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.deepEqual(await response.json(), body);
}

test('GitHub login binds browser state, uses PKCE and creates only an opaque minimal session', async t => {
  const { base, calls, request, login } = await fixture(t);
  const { cookie, session, sessionCookie, response, flow } = await login();
  assert.equal(flow.url.origin + flow.url.pathname, 'https://github.com/login/oauth/authorize');
  assert.equal(flow.url.searchParams.get('redirect_uri'), `${base}/admin/auth/github/callback`);
  assert.equal(flow.url.searchParams.get('client_id'), 'test-client');
  assert.equal(flow.url.searchParams.get('scope'), '');
  assert.equal(flow.url.searchParams.get('code_challenge_method'), 'S256');
  assert.equal(calls.length, 2);
  assert.equal(calls[0].url, 'https://github.com/login/oauth/access_token');
  assert.equal(calls[0].method, 'POST');
  const grantBody = new URLSearchParams(calls[0].body);
  assert.equal(grantBody.get('client_secret'), 'test-secret');
  assert.equal(grantBody.get('redirect_uri'), `${base}/admin/auth/github/callback`);
  assert.equal(grantBody.get('code'), 'one-use-provider-code');
  const verifier = grantBody.get('code_verifier');
  assert.match(verifier, /^[A-Za-z0-9_-]{43}$/);
  assert.equal(createHash('sha256').update(verifier).digest('base64url'), flow.url.searchParams.get('code_challenge'));
  assert.equal(calls[1].url, 'https://api.github.com/user');
  assert.equal(calls[1].headers.Authorization, 'Bearer provider-only-token');
  assert.ok(calls.every(call => call.redirect === 'error' && call.signal instanceof AbortSignal));
  assert.deepEqual(session, { githubEnabled: true, tokenEnabled: true, authenticated: true,
    user: USER, csrfToken: session.csrfToken, method: 'github' });
  assert.match(session.csrfToken, /^[A-Za-z0-9_-]{43}$/);
  assert.match(cookie, /^keystone_admin_dev_session=[A-Za-z0-9_-]{43}$/);
  for (const header of [sessionCookie, flow.flow]) {
    assert.match(header, /; HttpOnly/);
    assert.match(header, /; SameSite=Lax/);
    assert.match(header, /; Path=\//);
    assert.doesNotMatch(header, /; (Secure|Domain)=?/);
  }
  assert.match(sessionCookie, /; Max-Age=28800/);
  assert.match(flow.flow, /; Max-Age=600/);
  assert.equal(response.headers.get('referrer-policy'), 'no-referrer');
  assert.ok(!JSON.stringify(session).includes('provider-only-token'));
  await expectJson(await request('/admin/api/state', { headers: { Cookie: cookie } }), 200, { ok: true });
  const publicSession = await request('/admin/auth/session', { headers: { Origin: 'https://elsewhere.example' } });
  assert.equal(publicSession.headers.get('access-control-allow-origin'), null);
  await expectJson(publicSession, 200, { githubEnabled: true, tokenEnabled: true, authenticated: false,
    user: null, csrfToken: null, method: null });
});

test('cookie mutations and logout require the exact origin and session CSRF token', async t => {
  const { base, request, login, begin, callback } = await fixture(t);
  const { cookie, session } = await login();
  const mutation = headers => request('/admin/api/config', { method: 'POST', headers: { Cookie: cookie, ...headers } });
  for (const headers of [{}, { Origin: base }, { Origin: 'null', 'X-CSRF-Token': session.csrfToken },
    { Origin: `${base}/`, 'X-CSRF-Token': session.csrfToken },
    { Origin: 'https://elsewhere.example', 'X-CSRF-Token': session.csrfToken },
    { Origin: base, 'X-CSRF-Token': 'incorrect' }]) {
    await expectJson(await mutation(headers), 403, { error: 'forbidden' });
  }
  await expectJson(await mutation({ Origin: base, 'X-CSRF-Token': session.csrfToken }), 200, { changed: true });
  await expectJson(await request('/admin/auth/logout', { method: 'POST', headers: { Cookie: cookie } }), 403, { error: 'forbidden' });
  const flow = await begin(cookie);
  const logout = await request('/admin/auth/logout', { method: 'POST', headers: {
    Cookie: `${cookie}; ${flow.cookie}`, Origin: base, 'X-CSRF-Token': session.csrfToken
  } });
  assert.equal(logout.status, 204);
  assert.equal(logout.headers.getSetCookie().length, 2);
  assert.ok(logout.headers.getSetCookie().every(value => value.includes('Expires=Thu, 01 Jan 1970')));
  // Reusing the original opaque credential proves invalidation happened on the server.
  await expectJson(await request('/admin/api/state', { headers: { Cookie: cookie } }), 401, { error: 'unauthorized' });
  assert.equal((await callback(flow)).headers.get('location'), '/admin?login_error=invalid_state');
});

test('valid bearer remains usable without browser credentials and invalid explicit headers cannot fall back', async t => {
  const { request, login } = await fixture(t);
  const { cookie } = await login();
  await expectJson(await request('/admin/api/config', { method: 'POST', headers: { Authorization: `bEaReR   ${TOKEN}`,
    Cookie: 'keystone_admin_dev_session=malformed', Origin: 'https://elsewhere.example' } }), 200, { changed: true });
  for (const authorization of ['Bearer wrong', 'Basic anything', 'Bearer']) {
    const response = await request('/admin/api/state', { headers: { Cookie: cookie, Authorization: authorization } });
    assert.equal(response.headers.get('www-authenticate'), 'Bearer');
    await expectJson(response, 401, { error: 'unauthorized' });
  }
  const anonymous = await (await request('/admin/auth/session', {
    headers: { Cookie: cookie, Authorization: 'Bearer wrong' }
  })).json();
  assert.equal(anonymous.authenticated, false);
  assert.equal(anonymous.csrfToken, null);
  const bearerSession = await (await request('/admin/auth/session', { headers: { Authorization: `Bearer ${TOKEN}` } })).json();
  assert.equal(bearerSession.method, 'token');
  assert.equal(bearerSession.user, null);
  assert.equal(bearerSession.csrfToken, null);
  const logout = await request('/admin/auth/logout', { method: 'POST', headers: { Cookie: cookie, Authorization: `Bearer ${TOKEN}` } });
  assert.equal(logout.status, 204);
  assert.equal((await request('/admin/api/state', { headers: { Cookie: cookie } })).status, 401);
});

test('authorization uses immutable numeric IDs, never a matching username or malformed provider identity', async t => {
  for (const identity of [{ id: 999, login: USER.login }, { id: Number.MAX_SAFE_INTEGER + 1, login: USER.login },
    { id: '0268293952', login: USER.login }, { id: USER.login, login: USER.login }]) {
    const f = await fixture(t, { identity });
    const flow = await f.begin();
    const result = await f.callback(flow);
    assert.equal(result.headers.get('location'), '/admin?login_error=not_allowed');
    assert.ok(!result.headers.getSetCookie().some(cookie => cookieName(cookie).endsWith('session')));
    assert.equal((await (await f.request('/admin/auth/session')).json()).authenticated, false);
  }
  const renamed = await fixture(t, { identity: { id: ID, login: 'renamed-team-member' } });
  assert.equal((await renamed.login()).session.user.login, 'renamed-team-member');
  const noLogin = await fixture(t, { identity: { id: ID, login: '' } });
  assert.equal((await noLogin.callback(await noLogin.begin())).headers.get('location'), '/admin?login_error=failed');
});

test('callback state is browser-bound, short-lived, one-use, and consumed on denial or malformed input', async t => {
  let time = 1000;
  const { calls, request, begin, callback } = await fixture(t, { now: () => time, flowMs: 100 });
  const flow = await begin();
  const other = await begin();
  const mismatch = await callback(flow, undefined, { Cookie: other.cookie });
  assert.equal(mismatch.headers.get('location'), '/admin?login_error=invalid_state');
  assert.equal((await callback(other)).headers.get('location'), '/admin?login_error=invalid_state');
  const noCookie = await request(`/admin/auth/github/callback?state=${flow.state}&code=code`);
  assert.equal(noCookie.headers.get('location'), '/admin?login_error=invalid_state');
  const success = await callback(flow);
  assert.equal(success.headers.get('location'), '/admin');
  assert.equal((await callback(flow)).headers.get('location'), '/admin?login_error=invalid_state');
  const denied = await begin();
  assert.equal((await callback(denied, { state: denied.state, error: 'access_denied', error_description: 'secret details' }))
    .headers.get('location'), '/admin?login_error=denied');
  assert.equal((await callback(denied)).headers.get('location'), '/admin?login_error=invalid_state');
  const malformed = await begin();
  assert.equal((await callback(malformed, { state: malformed.state })).headers.get('location'), '/admin?login_error=failed');
  assert.equal((await callback(malformed)).headers.get('location'), '/admin?login_error=invalid_state');
  const expired = await begin();
  time += 100;
  assert.equal((await callback(expired)).headers.get('location'), '/admin?login_error=invalid_state');
  assert.equal(calls.length, 2);
});

test('concurrent duplicate callbacks cannot exchange a code twice', async t => {
  let release;
  let started;
  const awaitingProvider = new Promise(resolve => { started = resolve; });
  const provider = async url => {
    if (url === 'https://api.github.com/user') return Response.json(USER);
    started();
    await new Promise(resolve => { release = resolve; });
    return Response.json({ access_token: 'provider-only-token' });
  };
  const { begin, callback, calls } = await fixture(t, { provider });
  const flow = await begin();
  const first = callback(flow);
  await awaitingProvider;
  assert.equal((await callback(flow)).headers.get('location'), '/admin?login_error=invalid_state');
  release();
  assert.equal((await first).headers.get('location'), '/admin');
  assert.equal(calls.length, 2);
});

test('logout cancels an in-flight login even if another tab no longer sends its flow cookie', async t => {
  let hold = false;
  let release;
  let started;
  const awaitingProvider = new Promise(resolve => { started = resolve; });
  const provider = async url => {
    if (url === 'https://api.github.com/user') return Response.json(USER);
    if (hold) {
      started();
      await new Promise(resolve => { release = resolve; });
    }
    return Response.json({ access_token: 'provider-only-token' });
  };
  const { base, request, login, begin, callback } = await fixture(t, { provider });
  const { cookie, session } = await login();
  const flow = await begin(cookie);
  hold = true;
  const pendingLogin = callback(flow, undefined, { Cookie: `${cookie}; ${flow.cookie}` });
  await awaitingProvider;
  const replay = await callback(flow);
  assert.equal(replay.headers.get('location'), '/admin?login_error=invalid_state');
  assert.equal(replay.headers.get('set-cookie'), null);
  const logout = await request('/admin/auth/logout', { method: 'POST', headers: {
    Cookie: cookie, Origin: base, 'X-CSRF-Token': session.csrfToken
  } });
  assert.equal(logout.status, 204);
  release();
  const completed = await pendingLogin;
  assert.equal(completed.headers.get('location'), '/admin?login_error=invalid_state');
  assert.ok(!completed.headers.getSetCookie().some(value => cookieName(value).endsWith('session')));
  assert.equal((await request('/admin/api/state', { headers: { Cookie: cookie } })).status, 401);
});

test('a rejected account cannot replace the browser\'s existing authorized session', async t => {
  let identity = USER;
  const provider = async url => Response.json(url === 'https://api.github.com/user'
    ? identity : { access_token: 'provider-only-token' });
  const { request, login, begin, callback } = await fixture(t, { provider });
  const { cookie } = await login();
  identity = { id: '999', login: USER.login };
  const flow = await begin(cookie);
  const denied = await callback(flow, undefined, { Cookie: `${cookie}; ${flow.cookie}` });
  assert.equal(denied.headers.get('location'), '/admin?login_error=not_allowed');
  assert.ok(!denied.headers.getSetCookie().some(value => cookieName(value).endsWith('session')));
  const session = await (await request('/admin/auth/session', { headers: { Cookie: cookie } })).json();
  assert.equal(session.authenticated, true);
  assert.deepEqual(session.user, USER);
});

test('anonymous sign-in starts cannot push out a sign-in in progress', async t => {
  const { calls, begin, callback } = await fixture(t, { maxExchanges: 1, maxFinished: 1 });
  const admin = await begin();
  for (let i = 0; i < 1001; i++) await begin(); // More than the 1000 pending flows the old store held.
  assert.equal((await callback(admin)).headers.get('location'), '/admin');
  assert.equal(calls.length, 2);
});

test('a full exchange limit refuses new callbacks without dropping the one under way', async t => {
  let release;
  let started;
  const awaitingProvider = new Promise(resolve => { started = resolve; });
  let hold = true;
  const provider = async url => {
    if (url === 'https://api.github.com/user') return Response.json(USER);
    if (hold) { hold = false; started(); await new Promise(resolve => { release = resolve; }); }
    return Response.json({ access_token: 'provider-only-token' });
  };
  const { begin, callback, calls } = await fixture(t, { provider, maxExchanges: 1 });
  const first = await begin();
  const second = await begin();
  const firstDone = callback(first);
  await awaitingProvider;
  assert.equal((await callback(second)).headers.get('location'), '/admin?login_error=failed');
  release();
  assert.equal((await firstDone).headers.get('location'), '/admin');
  assert.equal(calls.length, 2);
});

test('a changed or foreign sign-in cookie is refused before contacting GitHub', async t => {
  const { calls, begin, callback } = await fixture(t);
  const flow = await begin();
  const [name, value] = flow.cookie.split('=');
  const flipped = value.slice(0, -2) + (value.at(-2) === 'A' ? 'B' : 'A') + value.at(-1);
  const tampered = { ...flow, cookie: `${name}=${flipped}` };
  assert.equal((await callback(tampered)).headers.get('location'), '/admin?login_error=invalid_state');
  const other = await fixture(t);
  const foreign = await other.begin();
  assert.equal((await callback({ ...foreign, cookie: `${name}=${foreign.cookie.split('=')[1]}` })).headers.get('location'),
    '/admin?login_error=invalid_state');
  assert.equal(calls.length, 0);
});

test('absolute session expiry and bounded stores fail closed without extending authentication on reads', async t => {
  let time = 1000;
  const { request, login } = await fixture(t, { now: () => time, sessionMs: 100, maxSessions: 1 });
  const first = await login();
  const second = await login();
  assert.equal((await request('/admin/api/state', { headers: { Cookie: first.cookie } })).status, 401);
  time += 99;
  assert.equal((await request('/admin/api/state', { headers: { Cookie: second.cookie } })).status, 200);
  time += 1;
  assert.equal((await request('/admin/api/state', { headers: { Cookie: second.cookie } })).status, 401);
  const session = await (await request('/admin/auth/session', { headers: { Cookie: second.cookie } })).json();
  assert.equal(session.authenticated, false);
  assert.equal(session.user, null);
  assert.equal(session.csrfToken, null);
});

test('starting GitHub login replaces a single legacy or malformed flow cookie and completes normally', async t => {
  const { calls, request, begin, callback } = await fixture(t);
  for (const value of ['A'.repeat(43), '%broken']) {
    const stale = `keystone_admin_dev_oauth=${value}`;
    const flow = await begin(stale);
    assert.match(flow.cookie, /^keystone_admin_dev_oauth=[A-Za-z0-9_-]{64,2048}$/);
    assert.notEqual(flow.cookie, stale);
    // The exception applies only to starting a new flow, never to using the old credential.
    const rejected = await callback(flow, undefined, { Cookie: stale });
    assert.equal(rejected.headers.get('location'), '/admin?login_error=invalid_state');
    const response = await callback(flow);
    assert.equal(response.status, 303);
    assert.equal(response.headers.get('location'), '/admin');
    const cookie = cookiePair(response.headers.getSetCookie().find(value => cookieName(value).endsWith('session')));
    await expectJson(await request('/admin/api/state', { headers: { Cookie: cookie } }), 200, { ok: true });
    await expectJson(await request('/admin/api/state', { headers: { Cookie: `${cookie}; ${stale}` } }),
      401, { error: 'unauthorized' });
  }
  assert.equal(calls.length, 4);
});

test('starting GitHub login still rejects duplicate auth cookies and malformed session cookies', async t => {
  const { calls, request, begin, login } = await fixture(t);
  const { cookie } = await login();
  const flow = await begin();
  const badFlow = 'keystone_admin_dev_oauth=%broken';
  for (const invalid of [`${flow.cookie}; ${flow.cookie}`, `${flow.cookie}; ${badFlow}`,
    `${badFlow}; ${flow.cookie}`, `${badFlow}; ${badFlow}`, `${cookie}; ${cookie}`,
    'keystone_admin_dev_session=%broken', 'keystone_admin_dev_session', `${cookie}=`]) {
    const response = await request('/admin/auth/github', { headers: { Cookie: invalid } });
    assert.equal(response.headers.get('set-cookie'), null);
    await expectJson(response, 401, { error: 'unauthorized' });
  }
  assert.equal(calls.length, 2);
});

test('duplicate and invalid browser cookies deny API access and callbacks safely', async t => {
  const { request, login, begin, callback } = await fixture(t);
  const { cookie } = await login();
  for (const malformed of [`${cookie}; ${cookie}`, `${cookie}; keystone_admin_dev_oauth=bad`,
    `${cookieName(cookie)}=%broken`, cookieName(cookie), `${cookie}=`]) {
    await expectJson(await request('/admin/api/state', { headers: { Cookie: malformed } }), 401, { error: 'unauthorized' });
  }
  const flow = await begin();
  const response = await callback(flow, undefined, { Cookie: `${flow.cookie}; ${flow.cookie}` });
  assert.equal(response.headers.get('location'), '/admin?login_error=invalid_state');
  assert.equal((await request('/admin/auth/github', { headers: { Cookie: `${cookie}; ${cookie}` } })).status, 401);
});

test('provider rejection, redirects, invalid JSON and timeout become fixed sanitized errors', async t => {
  for (const provider of [async () => new Response('secret failure', { status: 500 }),
    async () => new Response(null, { status: 302, headers: { Location: 'https://evil.example' } }),
    async () => new Response('not json'), async () => Response.json({ error: 'bad_verification_code', error_description: 'secret' }),
    async () => { throw new Error('secret provider details'); },
    async () => new Promise(() => {})]) {
    const f = await fixture(t, { provider, fetchTimeoutMs: 20 });
    const response = await f.callback(await f.begin());
    assert.equal(response.status, 303);
    assert.equal(response.headers.get('location'), '/admin?login_error=failed');
    assert.ok(!response.headers.getSetCookie().some(cookie => cookieName(cookie).endsWith('session')));
    assert.equal(f.calls[0].redirect, 'error');
  }
  const userFailure = await fixture(t, { provider: async url => url === 'https://api.github.com/user'
    ? new Response('secret user failure', { status: 403 }) : Response.json({ access_token: 'provider-only-token' }) });
  assert.equal((await userFailure.callback(await userFailure.begin())).headers.get('location'), '/admin?login_error=failed');
});

test('HTTPS deployments use Secure host-only cookies and the configured origin for CSRF', async t => {
  const { request, login } = await fixture(t, { github: { callbackUrl: 'https://admin.example/admin/auth/github/callback' } });
  const { sessionCookie, flow, cookie, session } = await login();
  assert.match(sessionCookie, /^__Host-keystone_admin_session=/);
  assert.match(flow.flow, /^__Host-keystone_admin_oauth=/);
  for (const header of [sessionCookie, flow.flow]) {
    assert.match(header, /; Secure/);
    assert.match(header, /; HttpOnly/);
    assert.match(header, /; Path=\//);
    assert.match(header, /; SameSite=Lax/);
    assert.doesNotMatch(header, /; Domain=/);
  }
  await expectJson(await request('/admin/api/config', { method: 'POST', headers: {
    Cookie: cookie, Origin: 'https://admin.example', 'X-CSRF-Token': session.csrfToken
  } }), 200, { changed: true });
});

test('disabled and token-only configurations preserve legacy API responses', async t => {
  const disabled = await fixture(t, { github: false, token: '' });
  await expectJson(await disabled.request('/admin/api/state'), 503, { error: 'admin api is off: set ADMIN_TOKEN or GitHub admin login' });
  await expectJson(await disabled.request('/admin/auth/session'), 200, {
    githubEnabled: false, tokenEnabled: false, authenticated: false, user: null, csrfToken: null, method: null
  });
  assert.equal((await disabled.request('/admin/auth/github')).status, 503);
  assert.equal((await disabled.request('/admin/auth/github/callback?code=secret')).status, 503);
  const tokenOnly = await fixture(t, { github: false });
  await expectJson(await tokenOnly.request('/admin/api/state'), 401, { error: 'unauthorized' });
  await expectJson(await tokenOnly.request('/admin/api/state', { headers: { Authorization: `Bearer ${TOKEN}` } }), 200, { ok: true });
  const githubOnly = await fixture(t, { token: '' });
  assert.equal((await githubOnly.login()).session.tokenEnabled, false);
});

test('partial configuration, unsafe identities and noncanonical/insecure callbacks fail at startup', () => {
  const valid = configured('https://admin.example/admin/auth/github/callback');
  for (const github of [{ clientId: 'only-one' }, { ...valid, clientSecret: '' }, { ...valid, allowedUserIds: [] },
    { ...valid, allowedUserIds: ['xiln630'] }, { ...valid, allowedUserIds: [Number.MAX_SAFE_INTEGER + 1] },
    { ...valid, allowedUserIds: [0] }, { ...valid, allowedUserIds: ['01'] },
    ...['http://admin.example/admin/auth/github/callback', 'http://127.1/admin/auth/github/callback',
      'https://user:pass@admin.example/admin/auth/github/callback', 'https://admin.example/wrong',
      'https://admin.example/admin/auth/github/callback?', 'https://admin.example/admin/auth/github/callback#fragment']
      .map(callbackUrl => ({ ...valid, callbackUrl }))]) {
    assert.throws(() => createAdminAuth({ github }), /GitHub admin/);
  }
  assert.doesNotThrow(() => createAdminAuth({ github: configured('http://localhost:3000/admin/auth/github/callback') }));
  assert.doesNotThrow(() => createAdminAuth({ github: {} }));
});
