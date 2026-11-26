'use strict';

const http = require('node:http');
const { Pool } = require('pg');
const config = require('./config');
const { createApp } = require('./app');

const pool = new Pool(config.db);
pool.on('error', (err) => console.error('[pg] erreur client inactif :', err.message));

const server = http.createServer(createApp(pool));

// Keep-alive côté amont : Nginx garde 32 connexions ouvertes vers Node.
// keepAliveTimeout doit être supérieur à celui de Nginx pour éviter les 502.
server.keepAliveTimeout = 65_000;
server.headersTimeout = 66_000;
server.requestTimeout = 30_000;

server.listen(config.port, () => {
  console.log(`social-api à l'écoute sur :${config.port} (pool pg max=${config.db.max})`);
});

let shuttingDown = false;
async function shutdown(signal) {
  if (shuttingDown) return;
  shuttingDown = true;
  console.log(`${signal} reçu, arrêt en cours…`);
  server.close(async () => {
    await pool.end().catch(() => {});
    process.exit(0);
  });
  server.closeIdleConnections?.();
  setTimeout(() => process.exit(1), 10_000).unref();
}
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
