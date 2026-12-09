import test from 'node:test';
import assert from 'node:assert/strict';
import { createGameServer } from '../src/server.js';

const origin = 'http://127.0.0.1:3000';
const config = {
  clientId: 'test-client', clientSecret: 'test-secret',
  callbackUrl: `${origin}/admin/auth/github/callback`, allowedUserIds: ['268293952']
};

test('GitHub sessions protect the real admin API and writes without an ADMIN_TOKEN', async t => {
  const server = createGameServer({
    adminGithub: config,
    adminGithubFetch: async url => new Response(JSON.stringify(url === 'https://github.com/login/oauth/access_token'
      ? { access_token: 'provider-token', token_type: 'bearer' } : { id: 268293952, login: 'xiln630' }),
    { headers: { 'Content-Type': 'application/json' } })
  });
  t.after(() => server.close());
  const address = await server.listen(0);
  const base = `http://127.0.0.1:${address.port}`;
  const request = (path, init) => fetch(base + path, { redirect: 'manual', ...init });
  const anonymous = await request('/admin/auth/session');
  assert.equal(anonymous.status, 200);
  assert.equal(anonymous.headers.get('cache-control'), 'no-store');
  assert.deepEqual(await anonymous.json(), {
    githubEnabled: true, tokenEnabled: false, authenticated: false, user: null, csrfToken: null, method: null
  });
  assert.equal((await request('/admin/api/state')).status, 401);
  const login = await request('/admin/auth/github');
  assert.equal(login.status, 303);
  const state = new URL(login.headers.get('location')).searchParams.get('state');
  const flowCookie = login.headers.getSetCookie().map(cookie => cookie.split(';')[0]).join('; ');
  const callback = await request(`/admin/auth/github/callback?state=${state}&code=test-code`, { headers: { Cookie: flowCookie } });
  assert.equal(callback.status, 303);
  assert.equal(callback.headers.get('location'), '/admin');
  const cookie = callback.headers.getSetCookie().find(value => value.startsWith('keystone_admin_dev_session=')).split(';')[0];
  const session = await (await request('/admin/auth/session', { headers: { Cookie: cookie } })).json();
  assert.deepEqual(session.user, { id: '268293952', login: 'xiln630' });
  assert.equal(session.method, 'github');
  assert.equal(session.authenticated, true);
  assert.equal((await request('/admin/api/state', { headers: { Cookie: cookie } })).status, 200);

  const mutation = headers => request('/admin/api/config', {
    method: 'POST', headers: { Cookie: cookie, 'Content-Type': 'application/json', ...headers },
    body: JSON.stringify({ ghostsEnabled: true })
  });
  assert.equal((await mutation({ Origin: origin })).status, 403);
  assert.equal(server.game.settings.ghostsEnabled, false);
  const saved = await mutation({ Origin: origin, 'X-CSRF-Token': session.csrfToken });
  assert.equal(saved.status, 200);
  assert.equal((await saved.json()).nextMatchSettings.ghostsEnabled, true);
  assert.equal(server.game.settings.ghostsEnabled, true);
  const logout = await request('/admin/auth/logout', {
    method: 'POST', headers: { Cookie: cookie, Origin: origin, 'X-CSRF-Token': session.csrfToken }
  });
  assert.equal(logout.status, 204);
  assert.equal((await request('/admin/api/state', { headers: { Cookie: cookie } })).status, 401);
  assert.equal((await (await request('/admin/auth/session', { headers: { Cookie: cookie } })).json()).authenticated, false);
});

test('the real admin API retains bearer compatibility alongside GitHub login', async t => {
  const server = createGameServer({ adminToken: 'legacy-test-token', adminGithub: config });
  t.after(() => server.close());
  const address = await server.listen(0);
  const base = `http://127.0.0.1:${address.port}`;
  const response = await fetch(base + '/admin/api/config', {
    method: 'POST', headers: { Authorization: 'Bearer legacy-test-token', 'Content-Type': 'application/json' },
    body: JSON.stringify({ ghostsEnabled: true })
  });
  assert.equal(response.status, 200);
  assert.equal((await response.json()).nextMatchSettings.ghostsEnabled, true);
  const status = await (await fetch(base + '/admin/auth/session', {
    headers: { Authorization: 'Bearer legacy-test-token' }
  })).json();
  assert.equal(status.githubEnabled, true);
  assert.equal(status.tokenEnabled, true);
  assert.equal(status.method, 'token');
  assert.equal(status.user, null);
  assert.equal(status.csrfToken, null);
});
