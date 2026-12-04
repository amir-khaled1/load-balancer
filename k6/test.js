// Test de charge commun aux 6 algos : meme charge, meme mix de requetes.
// Par defaut : MONTEE EN CHARGE (ramp-up) de START a MAX req/s pendant DURATION.
//   -> on voit a quel moment chaque algo decroche.
// Lancement : MAX=1500 DURATION=90s k6 run --summary-export results/round_robin.json k6/test.js
//   (en pratique, scripts/demo.sh s'en occupe)
// Charge fixe (optionnel) : MODE=constant RATE=200 DURATION=60s k6 run k6/test.js
//
// Mix de reference du README (§6.1) : 55 % feed, 25 % post_get, 15 % react, 5 % post_create.
// Donnees : le seed (db/init/02-seed.sql) contient les users 1..10000 et les posts 1..100000.

import http from 'k6/http';
import { check } from 'k6';

const BASE = __ENV.BASE_URL || 'http://localhost:8080';
const MODE = __ENV.MODE || 'ramp';              // 'ramp' (montee) ou 'constant'
const START = Number(__ENV.START || 50);         // ramp : req/s au debut
const MAX = Number(__ENV.MAX || 1500);           // ramp : req/s a la fin
const RATE = Number(__ENV.RATE || 200);          // constant : req/s fixes
const DURATION = __ENV.DURATION || '90s';
const TIMEOUT = __ENV.TIMEOUT || '10s';          // un client abandonne apres 10 s (compte en erreur)
const USERS = Number(__ENV.USERS || 10000);     // X-User-Id existants : 1..USERS
const POSTS = Number(__ENV.POSTS || 100000);    // posts existants : 1..POSTS

const REACTIONS = ['like', 'love', 'haha', 'wow', 'sad', 'angry'];
const rand = (n) => 1 + Math.floor(Math.random() * n);
const writeHeaders = () => ({ 'Content-Type': 'application/json', 'X-User-Id': String(rand(USERS)) });
const params = (name, headers) => ({ tags: { name }, timeout: TIMEOUT, ...(headers ? { headers } : {}) });

// Seuils tres larges : ils ne bloquent rien, ils servent juste a avoir
// le p95 PAR ROUTE dans le resume final.
const ROUTES = ['feed', 'post_get', 'react', 'post_create'];
const perRoute = {};
for (const r of ROUTES) perRoute[`http_req_duration{name:${r}}`] = ['p(95)<600000'];

export const options = {
  scenarios: {
    // Les requetes arrivent au rythme voulu, que le systeme suive ou non (comme de vrais clients).
    // Si le systeme sature, les requetes en retard apparaissent en "dropped_iterations".
    mix: MODE === 'constant'
      ? {
          executor: 'constant-arrival-rate',
          rate: RATE,
          timeUnit: '1s',
          duration: DURATION,
          preAllocatedVUs: 50,
          maxVUs: 500,
        }
      : {
          executor: 'ramping-arrival-rate',
          startRate: START,
          timeUnit: '1s',
          stages: [{ target: MAX, duration: DURATION }],
          preAllocatedVUs: 50,
          maxVUs: 500,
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
    res = http.get(`${BASE}/feed?limit=${rand(100)}`, params('feed'));
    check(res, { 'feed 200': (r) => r.status === 200 });
  } else if (x < 0.80) {
    res = http.get(`${BASE}/posts/${rand(POSTS)}`, params('post_get'));
    check(res, { 'post_get 200': (r) => r.status === 200 });
  } else if (x < 0.95) {
    const type = REACTIONS[Math.floor(Math.random() * REACTIONS.length)];
    res = http.post(`${BASE}/posts/${rand(POSTS)}`, JSON.stringify({ type }),
      params('react', writeHeaders()));
    check(res, { 'react 200': (r) => r.status === 200 });
  } else {
    res = http.post(`${BASE}/posts`, JSON.stringify({ content: 'test de charge' }),
      params('post_create', writeHeaders()));
    check(res, { 'post_create 201': (r) => r.status === 201 });
  }
}
