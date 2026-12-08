import { createCipheriv, createDecipheriv, createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import express from 'express';

const CALLBACK_PATH = '/admin/auth/github/callback';
const SESSION_MS = 8 * 60 * 60 * 1000;
const FLOW_MS = 10 * 60 * 1000;
const RANDOM_VALUE = /^[A-Za-z0-9_-]{43}$/;
const SEALED_VALUE = /^[A-Za-z0-9_-]{64,2048}$/; // iv + tag + an encrypted flow is always longer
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

// Only a new sign-in may discard a malformed flow cookie. Retain its key so duplicates still fail.
// All other malformed credentials and ambiguous cookies are rejected.
function cookies(req, formats, discardMalformed) {
  const result = {};
  for (const part of (req.get('Cookie') ?? '').split(';')) {
    const separator = part.indexOf('=');
    const name = (separator < 0 ? part : part.slice(0, separator)).trim();
    if (!Object.hasOwn(formats, name)) continue;
    const value = separator < 0 ? '' : part.slice(separator + 1).trim();
    const valid = formats[name].test(value);
    if (Object.hasOwn(result, name) || (!valid && name !== discardMalformed)) return null;
    result[name] = valid ? value : null;
  }
  return result;
}

// GitHub tokens exist only during the callback. Sessions hold a minimal identity and CSRF secret.
// A sign-in that has not reached the callback lives only in its browser's encrypted cookie, so
// anonymous requests to start sign-ins have no server store to fill or evict others from.
// The server tracks a flow only from its callback: while exchanging with GitHub (bounded by
// maxExchanges, refusing more instead of evicting) and once finished, so a replay is refused.
// Small injectable limits/durations keep expiry, resource limits and provider failures testable.
export function createAdminAuth({ token, github, githubFetch = fetch, now = Date.now,
  sessionMs = SESSION_MS, flowMs = FLOW_MS, maxExchanges = 100, maxFinished = 10000, maxSessions = 1000,
  fetchTimeoutMs = 5000 } = {}) {
  const config = githubConfig(github);
  for (const limit of [sessionMs, flowMs, maxExchanges, maxFinished, maxSessions, fetchTimeoutMs]) {
    if (!Number.isSafeInteger(limit) || limit <= 0) throw new Error('Admin auth limits must be positive safe integers');
  }
  const expected = typeof token === 'string' && token.trim() ? digest(token.trim()) : null;
  const enabled = Boolean(config || expected);
  const prefix = config?.secure ? '__Host-keystone_admin_' : 'keystone_admin_dev_';
  const sessionCookie = `${prefix}session`;
  const flowCookie = `${prefix}oauth`;
  const formats = { [sessionCookie]: RANDOM_VALUE, [flowCookie]: SEALED_VALUE };
  const cookieOptions = { httpOnly: true, secure: Boolean(config?.secure), sameSite: 'lax', path: '/' };
  const flowKey = randomBytes(32); // Per process: a restart ends sign-ins in progress, like sessions.
  const exchanges = new Map(); // flow id -> { sessionId, cancelled } while talking to GitHub
  const finished = new Map(); // flow id -> { expiresAt } for flows already used or cancelled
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
  // AES-256-GCM keeps the state and PKCE verifier secret and detects any change to the cookie.
  const seal = flow => {
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', flowKey, iv);
    const body = Buffer.concat([cipher.update(JSON.stringify(flow)), cipher.final()]);
    return Buffer.concat([iv, cipher.getAuthTag(), body]).toString('base64url');
  };
  const unseal = value => {
    try {
      const raw = Buffer.from(value, 'base64url');
      if (raw.length <= 28) return null;
      const decipher = createDecipheriv('aes-256-gcm', flowKey, raw.subarray(0, 12));
      decipher.setAuthTag(raw.subarray(12, 28));
      const flow = JSON.parse(Buffer.concat([decipher.update(raw.subarray(28)), decipher.final()]).toString());
      return [flow?.id, flow?.state, flow?.verifier].every(part => typeof part === 'string' && RANDOM_VALUE.test(part))
        && Number.isSafeInteger(flow.expiresAt) && (flow.sessionId === null || RANDOM_VALUE.test(flow.sessionId)) ? flow : null;
    } catch { return null; }
  };
  // Evicting a finished flow is safe: its GitHub code is single-use, so a replay still fails.
  const closeFlow = flow => {
    insert(finished, flow.id, { expiresAt: flow.expiresAt }, maxFinished);
    const exchange = exchanges.get(flow.id);
    if (exchange) exchange.cancelled = true;
  };
  const cancelFlows = sessionId => {
    if (sessionId) for (const exchange of exchanges.values()) if (exchange.sessionId === sessionId) exchange.cancelled = true;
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
    const values = cookies(req, formats);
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
    const values = cookies(req, formats, flowCookie);
    if (!values) return unauthorized(res);
    const previous = values[flowCookie] && unseal(values[flowCookie]);
    if (previous) closeFlow(previous);
    cancelFlows(values[sessionCookie]);
    prune(sessions);
    const sessionId = sessions.has(values[sessionCookie]) ? values[sessionCookie] : null;
    const flow = { id: random(), state: random(), verifier: random(), sessionId, expiresAt: now() + flowMs };
    res.cookie(flowCookie, seal(flow), { ...cookieOptions, maxAge: flowMs });
    const url = new URL('https://github.com/login/oauth/authorize');
    url.search = new URLSearchParams({ client_id: config.clientId, redirect_uri: config.callbackUrl, scope: '',
      state: flow.state, code_challenge: digest(flow.verifier).toString('base64url'), code_challenge_method: 'S256' });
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
    const values = cookies(req, formats);
    const flow = values?.[flowCookie] ? unseal(values[flowCookie]) : null;
    const { state, code, error } = req.query;
    prune(finished);
    if (flow && (finished.has(flow.id) || exchanges.has(flow.id))) return finish('invalid_state');
    clearCookie(res, flowCookie);
    if (!flow) return finish('invalid_state');
    // Consume synchronously, so a replay or a second tab cannot use this flow again.
    insert(finished, flow.id, { expiresAt: flow.expiresAt }, maxFinished);
    if (flow.expiresAt <= now() || typeof state !== 'string' || !RANDOM_VALUE.test(state)
      || !equal(state, flow.state)) return finish('invalid_state');
    if (error !== undefined || typeof code !== 'string' || !code || code.length > 1024) {
      return finish(error === 'access_denied' ? 'denied' : 'failed');
    }
    // Refuse rather than evict: an exchange already under way is never dropped for a new one.
    if (exchanges.size >= maxExchanges) return finish('failed');
    // Logout or a new sign-in marks the exchange cancelled while GitHub answers.
    const exchange = { sessionId: flow.sessionId, cancelled: false };
    exchanges.set(flow.id, exchange);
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
      if (exchange.cancelled || flow.expiresAt <= now()
        || (flow.sessionId && !sessions.has(flow.sessionId))) return finish('invalid_state');
      // Rotate a prior browser session only after identity verification succeeds.
      if (values[sessionCookie]) sessions.delete(values[sessionCookie]);
      const sessionId = random();
      insert(sessions, sessionId, { user: { id, login: identity.login }, csrfToken: random(),
        expiresAt: now() + sessionMs }, maxSessions);
      res.cookie(sessionCookie, sessionId, { ...cookieOptions, maxAge: sessionMs });
      return finish();
    } catch { return finish('failed'); }
    finally { exchanges.delete(flow.id); }
  });
  router.post('/logout', authorize, (req, res) => {
    const values = cookies(req, formats);
    if (values) {
      sessions.delete(values[sessionCookie]);
      const flow = values[flowCookie] && unseal(values[flowCookie]);
      if (flow) closeFlow(flow);
      cancelFlows(values[sessionCookie]);
    }
    clearCookie(res, sessionCookie);
    clearCookie(res, flowCookie);
    res.status(204).end();
  });
  return { router, authorize };
}
