'use strict';

const int = (v, def) => {
  const n = Number.parseInt(v, 10);
  return Number.isFinite(n) ? n : def;
};

module.exports = {
  port: int(process.env.PORT, 3000),
  db: {
    host: process.env.PGHOST || 'localhost',
    port: int(process.env.PGPORT, 5432),
    user: process.env.PGUSER || 'social',
    password: process.env.PGPASSWORD || 'social',
    database: process.env.PGDATABASE || 'social',
    // Cahier des charges §5 : pool pg max 20 connexions
    max: int(process.env.PG_POOL_MAX, 20),
    idleTimeoutMillis: int(process.env.PG_IDLE_TIMEOUT_MS, 30000),
    connectionTimeoutMillis: int(process.env.PG_CONNECT_TIMEOUT_MS, 5000),
    statement_timeout: int(process.env.PG_STATEMENT_TIMEOUT_MS, 10000),
  },
  feed: {
    defaultLimit: 20,
    maxLimit: 100,
  },
  maxBodyBytes: 16 * 1024,
};
