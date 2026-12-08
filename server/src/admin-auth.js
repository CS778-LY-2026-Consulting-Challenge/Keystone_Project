import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import express from 'express';

const CALLBACK_PATH = '/admin/auth/github/callback';
const SESSION_MS = 8 * 60 * 60 * 1000;
const FLOW_MS = 10 * 60 * 1000;
const RANDOM_VALUE = /^[A-Za-z0-9_-]{43}$/;
const digest = value => createHash('sha256').update(value).digest();
const equal = (left, right) => timingSafeEqual(digest(left), digest(right));
const random = () => randomBytes(32).toString('base64url');

function githubId(value) {
  if (typeof value === 'number') return Number.isSafeInteger(value) && value > 0 ? String(value) : null;
  if (typeof value !== 'string' || !/^[1-9]\d*$/.test(value) || !Number.isSafeInteger(Number(value))) return null;
  return value;
}

function githubConfig(value) {
  const fields = ['clientId', 'clientSecret', 'callbackUrl', 'allowedUserIds'];
  if (!value || fields.every(key => value[key] === undefined || value[key] === null || value[key] === '')) return null;
  if (!fields.slice(0, 3).every(key => typeof value[key] === 'string' && value[key].trim())
    || !Array.isArray(value.allowedUserIds) || !value.allowedUserIds.length) {
    throw new Error('GitHub admin login requires clientId, clientSecret, callbackUrl and allowedUserIds');
  }
  const ids = value.allowedUserIds.map(githubId);
  if (ids.some(id => !id)) throw new Error('GitHub admin allowedUserIds must contain positive safe numeric user IDs');
  let callback;
  try { callback = new URL(value.callbackUrl); } catch { throw new Error('Invalid GitHub admin callback URL'); }
  const localHttp = /^http:\/\/(?:localhost|127\.0\.0\.1)(?::\d+)?\/admin\/auth\/github\/callback$/i.test(value.callbackUrl);
  if ((callback.protocol !== 'https:' && !localHttp) || callback.username || callback.password
    || callback.pathname !== CALLBACK_PATH || /[?#]/.test(value.callbackUrl)) {
    throw new Error('GitHub admin callback URL must use HTTPS (or local HTTP) and /admin/auth/github/callback');
  }
  return {
    clientId: value.clientId.trim(), clientSecret: value.clientSecret.trim(),
    callbackUrl: callback.href, origin: callback.origin,
    secure: callback.protocol === 'https:', allowedUserIds: new Set(ids)
  };
}

// Read only our opaque cookies. Ambiguous or malformed credentials never select a session.
function cookies(req, names) {
  const result = {};
  for (const part of (req.get('Cookie') ?? '').split(';')) {
    const separator = part.indexOf('=');
    const name = (separator < 0 ? part : part.slice(0, separator)).trim();
    if (!names.includes(name)) continue;
    const value = separator < 0 ? '' : part.slice(separator + 1).trim();
    if (Object.hasOwn(result, name) || !RANDOM_VALUE.test(value)) return null;
    result[name] = value;
  }
  return result;
}

// GitHub tokens exist only during the callback. Sessions hold a minimal identity and CSRF secret.
// Small injectable limits/durations keep expiry, resource limits and provider failures testable.
export function createAdminAuth({ token, github, githubFetch = fetch, now = Date.now,
  sessionMs = SESSION_MS, flowMs = FLOW_MS, maxPending = 1000, maxSessions = 1000, fetchTimeoutMs = 5000 } = {}) {
  const config = githubConfig(github);
  for (const limit of [sessionMs, flowMs, maxPending, maxSessions, fetchTimeoutMs]) {
    if (!Number.isSafeInteger(limit) || limit <= 0) throw new Error('Admin auth limits must be positive safe integers');
  }
  const expected = typeof token === 'string' && token.trim() ? digest(token.trim()) : null;
  const enabled = Boolean(config || expected);
  const prefix = config?.secure ? '__Host-keystone_admin_' : 'keystone_admin_dev_';
  const sessionCookie = `${prefix}session`;
  const flowCookie = `${prefix}oauth`;
  const names = [sessionCookie, flowCookie];
  const cookieOptions = { httpOnly: true, secure: Boolean(config?.secure), sameSite: 'lax', path: '/' };
  const pending = new Map();
  const sessions = new Map();
  const router = express.Router();

  const prune = store => {
    const time = now();
    for (const [key, value] of store) if (value.expiresAt <= time) store.delete(key);
  };
  const insert = (store, key, value, limit) => {
    prune(store);
    while (store.size >= limit) store.delete(store.keys().next().value);
    store.set(key, value);
  };
  const clearCookie = (res, name) => res.clearCookie(name, cookieOptions);
  const cancelFlows = sessionId => {
    if (sessionId) for (const [key, flow] of pending) if (flow.sessionId === sessionId) pending.delete(key);
  };
  const unauthorized = res => res.status(401).set('WWW-Authenticate', 'Bearer').json({ error: 'unauthorized' });
  const unavailable = res => res.status(503).json({ error: 'admin api is off: set ADMIN_TOKEN or GitHub admin login' });
  const credentials = req => {
    prune(sessions);
    const authorization = req.get('Authorization');
    // An explicit invalid header must never silently use a browser's ambient credentials.
    if (authorization !== undefined) {
      const sent = /^Bearer +(.+)$/i.exec(authorization)?.[1].trim();
      return expected && sent && timingSafeEqual(digest(sent), expected) ? { method: 'token', user: null } : null;
    }
    const values = cookies(req, names);
    const session = values && sessions.get(values[sessionCookie]);
    return session ? { method: 'github', ...session } : null;
  };
  function authorize(req, res, next) {
    res.set('Cache-Control', 'no-store');
    if (!enabled) return unavailable(res);
    const auth = credentials(req);
    if (!auth) return unauthorized(res);
    if (auth.method === 'github' && !['GET', 'HEAD', 'OPTIONS'].includes(req.method)) {
      const csrf = req.get('X-CSRF-Token');
      if (req.get('Origin') !== config.origin || !csrf || !equal(csrf, auth.csrfToken)) {
        return res.status(403).json({ error: 'forbidden' });
      }
    }
    req.adminAuth = auth;
    next();
  }
  router.use((req, res, next) => {
    res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer', 'X-Content-Type-Options': 'nosniff' });
    next();
  });
  router.get('/session', (req, res) => {
    const auth = credentials(req);
    res.json({ githubEnabled: Boolean(config), tokenEnabled: Boolean(expected), authenticated: Boolean(auth),
      user: auth?.user ?? null, csrfToken: auth?.csrfToken ?? null, method: auth?.method ?? null });
  });
  router.get('/github', (req, res) => {
    if (!config) return res.status(503).json({ error: 'GitHub admin login is not configured' });
    const values = cookies(req, names);
    if (!values) return unauthorized(res);
    if (values[flowCookie]) pending.delete(values[flowCookie]);
    cancelFlows(values[sessionCookie]);
    prune(sessions);
    const sessionId = sessions.has(values[sessionCookie]) ? values[sessionCookie] : null;
    const browser = random();
    const state = random();
    const verifier = random();
    insert(pending, browser, { state, verifier, sessionId, expiresAt: now() + flowMs }, maxPending);
    res.cookie(flowCookie, browser, { ...cookieOptions, maxAge: flowMs });
    const url = new URL('https://github.com/login/oauth/authorize');
    url.search = new URLSearchParams({ client_id: config.clientId, redirect_uri: config.callbackUrl,
      scope: '', state, code_challenge: digest(verifier).toString('base64url'), code_challenge_method: 'S256' });
    res.redirect(303, url.href);
  });

  async function providerJson(url, options) {
    const controller = new AbortController();
    let timeout;
    try {
      return await Promise.race([
        (async () => {
          const response = await githubFetch(url, { ...options, redirect: 'error', signal: controller.signal });
          if (!response.ok) throw new Error('GitHub request failed');
          return await response.json();
        })(),
        new Promise((resolve, reject) => {
          timeout = setTimeout(() => { controller.abort(); reject(new Error('GitHub request timed out')); }, fetchTimeoutMs);
        })
      ]);
    } finally { clearTimeout(timeout); }
  }

  router.get('/github/callback', async (req, res) => {
    if (!config) return res.status(503).json({ error: 'GitHub admin login is not configured' });
    const finish = error => res.redirect(303, error ? `/admin?login_error=${error}` : '/admin');
    const values = cookies(req, names);
    const browser = values?.[flowCookie];
    const flow = browser && pending.get(browser);
    const { state, code, error } = req.query;
    if (flow?.used) return finish('invalid_state');
    clearCookie(res, flowCookie);
    if (!flow) return finish('invalid_state');
    // Consume synchronously, but keep the entry so logout/new login can cancel an in-flight exchange.
    flow.used = true;
    if (flow.expiresAt <= now() || typeof state !== 'string' || !RANDOM_VALUE.test(state)
      || !equal(state, flow.state)) {
      pending.delete(browser);
      return finish('invalid_state');
    }
    if (error !== undefined || typeof code !== 'string' || !code || code.length > 1024) {
      pending.delete(browser);
      return finish(error === 'access_denied' ? 'denied' : 'failed');
    }
    try {
      const grant = await providerJson('https://github.com/login/oauth/access_token', {
        method: 'POST', headers: { Accept: 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({ client_id: config.clientId, client_secret: config.clientSecret,
          code, redirect_uri: config.callbackUrl, code_verifier: flow.verifier }).toString()
      });
      if (typeof grant?.access_token !== 'string' || !grant.access_token || grant.error
        || (grant.token_type !== undefined && grant.token_type?.toLowerCase() !== 'bearer')) return finish('failed');
      const identity = await providerJson('https://api.github.com/user', {
        headers: { Accept: 'application/vnd.github+json', Authorization: `Bearer ${grant.access_token}`,
          'X-GitHub-Api-Version': '2022-11-28', 'User-Agent': 'Keystone-admin' }
      });
      const id = githubId(identity?.id);
      if (!id || !config.allowedUserIds.has(id)) return finish('not_allowed');
      if (typeof identity?.login !== 'string' || !identity.login.trim()) return finish('failed');
      prune(sessions);
      if (pending.get(browser) !== flow || flow.expiresAt <= now()
        || (flow.sessionId && !sessions.has(flow.sessionId))) return finish('invalid_state');
      // Rotate a prior browser session only after identity verification succeeds.
      if (values[sessionCookie]) sessions.delete(values[sessionCookie]);
      const sessionId = random();
      insert(sessions, sessionId, { user: { id, login: identity.login }, csrfToken: random(),
        expiresAt: now() + sessionMs }, maxSessions);
      res.cookie(sessionCookie, sessionId, { ...cookieOptions, maxAge: sessionMs });
      return finish();
    } catch { return finish('failed'); }
    finally { if (pending.get(browser) === flow) pending.delete(browser); }
  });
  router.post('/logout', authorize, (req, res) => {
    const values = cookies(req, names);
    if (values) {
      sessions.delete(values[sessionCookie]);
      pending.delete(values[flowCookie]);
      cancelFlows(values[sessionCookie]);
    }
    clearCookie(res, sessionCookie);
    clearCookie(res, flowCookie);
    res.status(204).end();
  });
  return { router, authorize };
}
