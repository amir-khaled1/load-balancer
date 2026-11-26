'use strict';

const config = require('./config');
const { HttpError, sendJson, readJsonBody } = require('./http');
const h = require('./handlers');

const POST_ID_RE = /^\/posts\/([^/]+)\/?$/;

/**
 * Crée le gestionnaire de requêtes HTTP. Le pool est injecté pour
 * faciliter les tests. Le service est sans état : plusieurs instances
 * peuvent tourner derrière Nginx (load balancing).
 */
function createApp(pool, { instanceId = process.env.HOSTNAME || 'local' } = {}) {
  return async function handler(req, res) {
    res.setHeader('X-Instance-Id', instanceId); // utile pour vérifier la répartition de charge
    const url = new URL(req.url, 'http://localhost');
    const path = url.pathname;
    const method = req.method;

    try {
      let result;

      if (path === '/health' && method === 'GET') {
        await pool.query('SELECT 1');
        result = { status: 200, body: { status: 'ok', instance: instanceId } };
      } else if ((path === '/feed' || path === '/feed/') && method === 'GET') {
        result = await h.getFeed(pool, url.searchParams);
      } else if ((path === '/posts' || path === '/posts/') && method === 'POST') {
        const body = await readJsonBody(req, config.maxBodyBytes);
        result = await h.createPost(pool, req, body);
      } else if (POST_ID_RE.test(path)) {
        const id = decodeURIComponent(path.match(POST_ID_RE)[1]);
        if (method === 'GET') {
          result = await h.getPost(pool, id);
        } else if (method === 'POST') {
          const body = await readJsonBody(req, config.maxBodyBytes);
          result = await h.reactToPost(pool, req, id, body);
        } else {
          throw new HttpError(405, 'Méthode non autorisée');
        }
      } else if (['/feed', '/posts', '/health'].includes(path)) {
        throw new HttpError(405, 'Méthode non autorisée');
      } else {
        throw new HttpError(404, 'Route introuvable');
      }

      sendJson(res, result.status, result.body);
    } catch (err) {
      if (err instanceof HttpError) {
        sendJson(res, err.status, { error: err.message });
      } else {
        console.error(`[${method} ${path}]`, err.code || '', err.message);
        const status = err.code === '57014' ? 503 : 500; // 57014 = statement timeout
        if (!res.headersSent) sendJson(res, status, { error: 'Erreur interne' });
        else res.destroy();
      }
    }
  };
}

module.exports = { createApp };
