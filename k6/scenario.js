/**
 * Projet N°9 – Load Balancer : scénarios de charge k6
 *
 * Parcours de l'utilisateur moyen (cahier des charges §6.2) :
 *   1. consulte le fil (2 à 6 s de lecture)
 *   2. ouvre un post
 *   3. réagit, patiente quelques secondes
 *   4. publie, puis retourne au fil
 *   raccourci : après une réaction, retour direct au fil sans publier
 *
 * Les probabilités ci-dessous donnent le mix cible (§6.1) :
 *   feed 55 % | post_get 25 % | react 15 % | post_create 5 %
 *   Par itération : feed = 1 + P_SCROLL = 1,1 ; post_get = P_OPEN = 0,5
 *                   react = 0,5 × 0,6 = 0,3 ; post_create = 0,3 × 1/3 = 0,1
 *   soit 1,1 : 0,5 : 0,3 : 0,1 = 55 : 25 : 15 : 5
 *
 * Utilisation :
 *   k6 run k6/scenario.js                               (profil "load")
 *   k6 run -e PROFILE=smoke  k6/scenario.js
 *   k6 run -e PROFILE=stress -e BASE_URL=http://localhost:8080 k6/scenario.js
 *   Profils : smoke | load | stress | spike | soak
 */
import http from 'k6/http';
import { check, sleep } from 'k6';
import { Counter } from 'k6/metrics';

const BASE_URL = __ENV.BASE_URL || 'http://localhost:8080';
const PROFILE = __ENV.PROFILE || 'load';
const USER_COUNT = Number(__ENV.USER_COUNT || 10000); // utilisateurs du seed

const P_SCROLL = 0.1; // charge une 2e page du fil (cursor)
const P_OPEN = 0.5; // ouvre un post après le fil
const P_REACT = 0.6; // réagit après avoir ouvert un post
const P_CREATE = 1 / 3; // publie après avoir réagi (sinon raccourci vers le fil)

const REACTIONS = ['like', 'love', 'haha', 'wow', 'sad', 'angry'];

const PROFILES = {
  smoke: [{ duration: '30s', target: 2 }],
  load: [
    { duration: '1m', target: 50 },
    { duration: '3m', target: 100 },
    { duration: '5m', target: 100 },
    { duration: '1m', target: 0 },
  ],
  stress: [
    { duration: '2m', target: 100 },
    { duration: '2m', target: 200 },
    { duration: '2m', target: 400 },
    { duration: '2m', target: 600 },
    { duration: '2m', target: 800 },
    { duration: '2m', target: 0 },
  ],
  spike: [
    { duration: '30s', target: 50 },
    { duration: '10s', target: 800 },
    { duration: '1m', target: 800 },
    { duration: '10s', target: 50 },
    { duration: '1m', target: 50 },
    { duration: '20s', target: 0 },
  ],
  soak: [
    { duration: '2m', target: 150 },
    { duration: '30m', target: 150 },
    { duration: '2m', target: 0 },
  ],
};

export const options = {
  scenarios: {
    average_user: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: PROFILES[PROFILE] || PROFILES.load,
      gracefulRampDown: '30s',
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    'http_req_duration{name:feed}': ['p(95)<500'],
    'http_req_duration{name:post_get}': ['p(95)<200'],
    'http_req_duration{name:react}': ['p(95)<500'],
    'http_req_duration{name:post_create}': ['p(95)<500'],
    checks: ['rate>0.99'],
  },
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

// Compteurs par action pour vérifier le mix réel en fin de test
const actions = {
  feed: new Counter('action_feed'),
  post_get: new Counter('action_post_get'),
  react: new Counter('action_react'),
  post_create: new Counter('action_post_create'),
};

const rand = (min, max) => min + Math.random() * (max - min);
const pick = (arr) => arr[Math.floor(Math.random() * arr.length)];
const userId = () => String(1 + Math.floor(Math.random() * USER_COUNT));
const jsonHeaders = (uid) => ({ 'Content-Type': 'application/json', 'X-User-Id': uid });

function getFeed(cursor) {
  const url = `${BASE_URL}/feed?limit=20${cursor ? `&cursor=${cursor}` : ''}`;
  const res = http.get(url, { tags: { name: 'feed' } });
  actions.feed.add(1);
  const ok = check(res, {
    'feed 200': (r) => r.status === 200,
    'feed a des items': (r) => Array.isArray(r.json('items')),
  });
  return ok ? res.json() : { items: [], next_cursor: null };
}

export default function () {
  const uid = userId();

  // 1. Consulter le fil (2 à 6 s de lecture)
  let feed = getFeed();
  sleep(rand(2, 6));
  if (Math.random() < P_SCROLL && feed.next_cursor) {
    feed = getFeed(feed.next_cursor);
    sleep(rand(2, 6));
  }

  if (Math.random() >= P_OPEN || feed.items.length === 0) return; // retour au fil

  // 2. Ouvrir un post
  const postId = pick(feed.items).id;
  const postRes = http.get(`${BASE_URL}/posts/${postId}`, { tags: { name: 'post_get' } });
  actions.post_get.add(1);
  check(postRes, { 'post_get 200': (r) => r.status === 200 });
  sleep(rand(1, 3));

  if (Math.random() >= P_REACT) return; // retour au fil

  // 3. Réagir puis patienter quelques secondes
  const reactRes = http.post(
    `${BASE_URL}/posts/${postId}`,
    JSON.stringify({ type: pick(REACTIONS) }),
    { headers: jsonHeaders(uid), tags: { name: 'react' } },
  );
  actions.react.add(1);
  check(reactRes, {
    'react 200': (r) => r.status === 200,
    'react renvoie reactions_count': (r) => typeof r.json('reactions_count') === 'number',
  });
  sleep(rand(2, 5));

  if (Math.random() >= P_CREATE) return; // raccourci : retour direct au fil

  // 4. Publier puis retourner au fil
  const createRes = http.post(
    `${BASE_URL}/posts`,
    JSON.stringify({ content: `Post k6 VU${__VU} itération ${__ITER} – ${Date.now()}` }),
    { headers: jsonHeaders(uid), tags: { name: 'post_create' } },
  );
  actions.post_create.add(1);
  check(createRes, { 'post_create 201': (r) => r.status === 201 });
  sleep(rand(1, 2));
}
