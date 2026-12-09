import { readFileSync } from 'node:fs';
import { STATUS_CODES } from 'node:http';
import express from 'express';
import { adminRouter } from './admin.js';
import { createAdminAuth } from './admin-auth.js';

// The admin page (#75): three static files, read once at start-up. The page holds no
// secrets, so it is served without the token; the admin API it calls checks the token.
const adminPageFile = (name, type) =>
  ({ type, body: readFileSync(new URL(`admin-page/${name}`, import.meta.url)) });
const ADMIN_PAGE = {
  '/admin': adminPageFile('index.html', 'text/html; charset=utf-8'),
  '/admin/admin-page.js': adminPageFile('admin-page.js', 'text/javascript; charset=utf-8'),
  '/admin/admin-page.css': adminPageFile('admin-page.css', 'text/css; charset=utf-8')
};
// The page loads only its own files, talks only to this server and cannot be put in a frame.
const ADMIN_PAGE_HEADERS = {
  'Cache-Control': 'no-store',
  'Content-Security-Policy': "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; "
    + "form-action 'none'; frame-ancestors 'none'; base-uri 'none'",
  'Referrer-Policy': 'no-referrer',
  'X-Content-Type-Options': 'nosniff'
};

// The server's HTTP routes. WebSocket upgrades on /ws go to ws, not through here.
export function createHttpApp({ game, metrics, adminToken, adminGithub, adminGithubFetch, eventLog, saveGhostConfig, onError }) {
  const app = express();
  // Express adds these headers by default. The server does not need them.
  app.disable('x-powered-by');
  app.disable('etag');

  app.get('/health', (req, res) => { res.json({ status: 'ok' }); });
  const auth = createAdminAuth({ token: adminToken, github: adminGithub, githubFetch: adminGithubFetch });
  app.use('/admin/auth', auth.router);
  app.use('/admin/api', adminRouter({ game, metrics, eventLog, saveGhostConfig, authorize: auth.authorize }));
  // Express matches /admin/ to the /admin route too.
  for (const [path, { type, body }] of Object.entries(ADMIN_PAGE)) {
    app.get(path, (req, res) => { res.set(ADMIN_PAGE_HEADERS).type(type).send(body); });
  }

  // Express answers unknown paths and errors with HTML pages by default. Keep them JSON.
  app.use((req, res) => { res.status(404).json({ error: 'not found' }); });
  app.use((error, req, res, next) => {
    if (res.headersSent) return next(error);
    // Only error codes Node knows by name; anything else, or a thrown non-Error, becomes 500.
    const status = error?.status >= 400 && error.status < 600 && STATUS_CODES[error.status] ? error.status : 500;
    if (status >= 500) onError(error);
    res.status(status).json({ error: STATUS_CODES[status].toLowerCase() });
  });
  return app;
}
