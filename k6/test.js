// Test de charge commun aux 6 algos : meme charge, meme mix de requetes.
// Lancement : RATE=40 DURATION=60s k6 run --summary-export results/round_robin.json k6/test.js
//   (en pratique, scripts/run-all.sh s'en occupe)

import http from 'k6/http';
import { check } from 'k6';

const BASE = __ENV.BASE_URL || 'http://localhost:8080';
const RATE = Number(__ENV.RATE || 40);          // requetes par seconde (fixe)
const DURATION = __ENV.DURATION || '60s';
const USERS = Number(__ENV.USERS || 20);        // X-User-Id utilises : 1..USERS

const JSON_HEADERS = { 'Content-Type': 'application/json' };
const userHeaders = (u) => ({ ...JSON_HEADERS, 'X-User-Id': String(u) });
const randUser = () => 1 + Math.floor(Math.random() * USERS);

// Seuils tres larges : ils ne bloquent rien, ils servent juste a avoir
// le p95 PAR ROUTE dans le resume final.
const ROUTES = ['feed', 'post_get', 'post_like', 'post_create'];
const perRoute = {};
for (const r of ROUTES) perRoute[`http_req_duration{name:${r}}`] = ['p(95)<600000'];

export const options = {
  scenarios: {
    mix: {
      // Arrivee constante : RATE requetes/s quoi qu'il arrive.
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

// Avant le test : cree quelques posts pour avoir des :id valides
export function setup() {
  const ids = [];
  for (let i = 0; i < 20; i++) {
    const res = http.post(`${BASE}/posts`, JSON.stringify({ content: `seed ${i}` }),
      { headers: userHeaders(1 + (i % USERS)), tags: { name: 'setup' } });
    if (res.status === 201) {
      const b = res.json();
      const id = b && (b.id ?? (b.post && b.post.id));   // adapter si la reponse a une autre forme
      if (id !== undefined && id !== null) ids.push(id);
    }
  }
  if (ids.length === 0) {
    throw new Error('setup : aucun post cree. Verifier POST /posts, X-User-Id (USERS) et le champ id de la reponse.');
  }
  return { ids };
}

// Mix de requetes : 30 % feed (lourd), 40 % lecture d'un post, 20 % like, 10 % creation
export default function (data) {
  const x = Math.random();
  const id = data.ids[Math.floor(Math.random() * data.ids.length)];
  let res;

  if (x < 0.30) {
    const limit = 1 + Math.floor(Math.random() * 100);   // duree variable
    res = http.get(`${BASE}/feed?limit=${limit}`, { tags: { name: 'feed' } });
    check(res, { 'feed 200': (r) => r.status === 200 });
  } else if (x < 0.70) {
    res = http.get(`${BASE}/posts/${id}`, { tags: { name: 'post_get' } });
    check(res, { 'post 200': (r) => r.status === 200 });
  } else if (x < 0.90) {
    res = http.post(`${BASE}/posts/${id}`, JSON.stringify({ type: 'like' }),
      { headers: userHeaders(randUser()), tags: { name: 'post_like' } });
    check(res, { 'like 200': (r) => r.status === 200 });
  } else {
    res = http.post(`${BASE}/posts`, JSON.stringify({ content: 'test de charge' }),
      { headers: userHeaders(randUser()), tags: { name: 'post_create' } });
    check(res, { 'create 201': (r) => r.status === 201 });
  }
}
