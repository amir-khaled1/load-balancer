'use strict';
/**
 * Tests d'intégration de l'API contre une vraie base PostgreSQL
 * (schéma + seed de db/init chargés au préalable).
 *
 *   PGHOST=localhost PGUSER=social PGPASSWORD=social PGDATABASE=social npm test
 */
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { Pool } = require('pg');
const config = require('../src/config');
const { createApp } = require('../src/app');

let server;
let base;
let pool;

before(async () => {
  pool = new Pool(config.db);
  server = http.createServer(createApp(pool, { instanceId: 'test' }));
  await new Promise((r) => server.listen(0, r));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  await new Promise((r) => server.close(r));
  await pool.end();
});

const post = (path, body, userId = '1') =>
  fetch(base + path, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(userId ? { 'X-User-Id': userId } : {}) },
    body: typeof body === 'string' ? body : JSON.stringify(body),
  });

test('GET /health', async () => {
  const res = await fetch(`${base}/health`);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('x-instance-id'), 'test');
});

test('POST /posts → 201 + post créé', async () => {
  const res = await post('/posts', { content: 'Bonjour le monde' }, '42');
  assert.equal(res.status, 201);
  const p = await res.json();
  assert.equal(p.content, 'Bonjour le monde');
  assert.equal(p.author_id, 42);
  assert.equal(p.reactions_count, 0);
  assert.ok(p.id > 0 && p.created_at);
});

test('POST /posts → 400 si contenu invalide', async () => {
  assert.equal((await post('/posts', {})).status, 400);
  assert.equal((await post('/posts', { content: '   ' })).status, 400);
  assert.equal((await post('/posts', { content: 'x'.repeat(281) })).status, 400);
  assert.equal((await post('/posts', { content: 42 })).status, 400);
  assert.equal((await post('/posts', '{pas du json')).status, 400);
  assert.equal((await post('/posts', { content: 'ok' }, null)).status, 400); // pas de X-User-Id
  assert.equal((await post('/posts', { content: 'ok' }, '99999999')).status, 400); // user inconnu
  assert.equal((await post('/posts', { content: 'é'.repeat(280) })).status, 201); // 280 caractères OK
});

test('GET /feed → pagination par curseur', async () => {
  const r1 = await fetch(`${base}/feed?limit=20`);
  assert.equal(r1.status, 200);
  const p1 = await r1.json();
  assert.equal(p1.items.length, 20);
  assert.equal(p1.next_cursor, p1.items[19].id);
  for (let i = 1; i < p1.items.length; i++) assert.ok(p1.items[i - 1].id > p1.items[i].id);

  const p2 = await (await fetch(`${base}/feed?limit=20&cursor=${p1.next_cursor}`)).json();
  assert.equal(p2.items.length, 20);
  assert.ok(p2.items[0].id < p1.next_cursor);

  const last = await (await fetch(`${base}/feed?limit=5&cursor=3`)).json();
  assert.deepEqual(last.items.map((p) => p.id), [2, 1]);
  assert.equal(last.next_cursor, null);

  const def = await (await fetch(`${base}/feed`)).json();
  assert.equal(def.items.length, 20);
});

test('GET /feed → 400 si paramètres invalides', async () => {
  for (const q of ['limit=0', 'limit=101', 'limit=abc', 'cursor=-3', 'cursor=abc']) {
    assert.equal((await fetch(`${base}/feed?${q}`)).status, 400, q);
  }
});

test('GET /posts/:id → 200 ou 404', async () => {
  const ok = await fetch(`${base}/posts/1`);
  assert.equal(ok.status, 200);
  const p = await ok.json();
  assert.equal(p.id, 1);
  assert.equal(typeof p.reactions_count, 'number');
  assert.equal((await fetch(`${base}/posts/999999999`)).status, 404);
  assert.equal((await fetch(`${base}/posts/abc`)).status, 404);
});

test('POST /posts/:id → réaction transactionnelle, une seule par utilisateur', async () => {
  const created = await (await post('/posts', { content: 'à réagir' }, '7')).json();
  const path = `/posts/${created.id}`;

  let r = await post(path, { type: 'like' }, '10');
  assert.equal(r.status, 200);
  assert.deepEqual(await r.json(), { reactions_count: 1 });

  r = await post(path, { type: 'love' }, '11');
  assert.deepEqual(await r.json(), { reactions_count: 2 });

  // même utilisateur : le type change, le compteur reste stable (ON CONFLICT)
  r = await post(path, { type: 'wow' }, '10');
  assert.equal(r.status, 200);
  assert.deepEqual(await r.json(), { reactions_count: 2 });

  const p = await (await fetch(base + path)).json();
  assert.equal(p.reactions_count, 2);
});

test('POST /posts/:id → réactions concurrentes : compteur cohérent', async () => {
  const created = await (await post('/posts', { content: 'concurrence' }, '3')).json();
  const path = `/posts/${created.id}`;
  const users = Array.from({ length: 15 }, (_, i) => String(100 + i));
  const results = await Promise.all([...users, ...users].map((u) => post(path, { type: 'like' }, u)));
  assert.ok(results.every((r) => r.status === 200));
  const p = await (await fetch(base + path)).json();
  assert.equal(p.reactions_count, 15);
});

test('POST /posts/:id → erreurs 400 / 404', async () => {
  assert.equal((await post('/posts/999999999', { type: 'like' })).status, 404);
  assert.equal((await post('/posts/1', { type: 'dislike' })).status, 400);
  assert.equal((await post('/posts/1', {})).status, 400);
  assert.equal((await post('/posts/1', { type: 'like' }, null)).status, 400);
  assert.equal((await post('/posts/1', { type: 'like' }, '99999999')).status, 400);
});

test('routes inconnues et méthodes non autorisées', async () => {
  assert.equal((await fetch(`${base}/nope`)).status, 404);
  assert.equal((await fetch(`${base}/feed`, { method: 'DELETE' })).status, 405);
  assert.equal((await fetch(`${base}/posts/1`, { method: 'PUT' })).status, 405);
});
