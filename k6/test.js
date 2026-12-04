// Test de charge commun aux 6 algos : meme charge, meme mix de requetes.
// Lancement : RATE=40 DURATION=60s k6 run --summary-export results/round_robin.json k6/test.js
//   (en pratique, scripts/run-all.sh s'en occupe)
//
// Mix de reference du README (§6.1) : 55 % feed, 25 % post_get, 15 % react, 5 % post_create.
// Donnees : le seed (db/init/02-seed.sql) contient les users 1..10000 et les posts 1..100000.

import http from 'k6/http';
import { check } from 'k6';

const BASE = __ENV.BASE_URL || 'http://localhost:8080';
const RATE = Number(__ENV.RATE || 40);          // requetes par seconde (fixe)
const DURATION = __ENV.DURATION || '60s';
const USERS = Number(__ENV.USERS || 10000);     // X-User-Id existants : 1..USERS
const POSTS = Number(__ENV.POSTS || 100000);    // posts existants : 1..POSTS

const REACTIONS = ['like', 'love', 'haha', 'wow', 'sad', 'angry'];
const rand = (n) => 1 + Math.floor(Math.random() * n);
const writeHeaders = () => ({ 'Content-Type': 'application/json', 'X-User-Id': String(rand(USERS)) });

// Seuils tres larges : ils ne bloquent rien, ils servent juste a avoir
// le p95 PAR ROUTE dans le resume final.
const ROUTES = ['feed', 'post_get', 'react', 'post_create'];
const perRoute = {};
for (const r of ROUTES) perRoute[`http_req_duration{name:${r}}`] = ['p(95)<600000'];

export const options = {
  scenarios: {
    mix: {
      // Arrivee constante : RATE requetes/s quoi qu'il arrive (meme charge pour chaque algo).
      // Si le systeme sature, les requetes en retard apparaissent en "dropped_iterations".
      executor: 'constant-arrival-rate',
      rate: RATE,
      timeUnit: '1s',
      duration: DURATION,
      preAllocatedVUs: 50,
      maxVUs: 400,
    },
  },
  thresholds: perRoute,
  summaryTrendStats: ['avg', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const x = Math.random();
  let res;

  if (x < 0.55) {
    // limite variable (1 a 100) : des requetes plus ou moins longues
    res = http.get(`${BASE}/feed?limit=${rand(100)}`, { tags: { name: 'feed' } });
    check(res, { 'feed 200': (r) => r.status === 200 });
  } else if (x < 0.80) {
    res = http.get(`${BASE}/posts/${rand(POSTS)}`, { tags: { name: 'post_get' } });
    check(res, { 'post_get 200': (r) => r.status === 200 });
  } else if (x < 0.95) {
    const type = REACTIONS[Math.floor(Math.random() * REACTIONS.length)];
    res = http.post(`${BASE}/posts/${rand(POSTS)}`, JSON.stringify({ type }),
      { headers: writeHeaders(), tags: { name: 'react' } });
    check(res, { 'react 200': (r) => r.status === 200 });
  } else {
    res = http.post(`${BASE}/posts`, JSON.stringify({ content: 'test de charge' }),
      { headers: writeHeaders(), tags: { name: 'post_create' } });
    check(res, { 'post_create 201': (r) => r.status === 201 });
  }
}