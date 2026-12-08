import { STATUS_CODES } from 'node:http';
import express from 'express';
import { adminRouter } from './admin.js';

// The server's HTTP routes. WebSocket upgrades on /ws go to ws, not through here.
export function createHttpApp({ game, metrics, adminToken, eventLog, saveGhostConfig, onError }) {
  const app = express();
  // Express adds these headers by default. The server does not need them.
  app.disable('x-powered-by');
  app.disable('etag');

  app.get('/health', (req, res) => { res.json({ status: 'ok' }); });
  app.use('/admin/api', adminRouter({ game, metrics, eventLog, saveGhostConfig, token: adminToken }));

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
