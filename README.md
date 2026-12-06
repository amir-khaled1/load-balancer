# Projet N°9 – Load Balancer · Service social media simplifié

Service cible des tests de charge : **Nginx → Node.js (1 instance, sans état) → PostgreSQL**.

```
social-api/
├── docker-compose.yml      # 3 conteneurs, limites CPU : Nginx 1, Node 1, PostgreSQL 2
├── nginx/nginx.conf        # reverse proxy, keepalive amont 32, timeouts, log $request_time
├── db/init/
│   ├── 01-schema.sql       # users, posts, reactions + index
│   └── 02-seed.sql         # 10 000 users, 100 000 posts, ~200 000 réactions
├── app/                    # API Node.js (node:http + pg, pool max 20)
│   ├── src/server.js       # démarrage, keep-alive, arrêt propre
│   ├── src/app.js          # routage
│   ├── src/handlers.js     # logique métier + SQL
│   └── test/api.test.js    # tests d'intégration
└── k6/scenario.js          # parcours utilisateur + mix 55/25/15/5
```

## Démarrage

```bash
docker compose up -d --build
curl http://localhost:8080/health
```

Le premier démarrage charge le schéma et le jeu de données (quelques secondes).
Pour repartir d'une base vierge : `docker compose down -v`.

## API

| Endpoint          | Description                 | Requête                                                            | Réponses                                                         |
| ----------------- | --------------------------- | ------------------------------------------------------------------ | ---------------------------------------------------------------- |
| `POST /posts`     | Créer un post               | corps `{"content": "..."}` (1–280 caractères), en-tête `X-User-Id` | `201` post créé · `400` contenu, en-tête ou utilisateur invalide |
| `GET /feed`       | Fil (pagination keyset)     | `?limit=20&cursor=<id>` (limit 1–100)                              | `200 {items, next_cursor}` · `400`                               |
| `GET /posts/:id`  | Voir un post                | —                                                                  | `200` post + `reactions_count` · `404`                           |
| `POST /posts/:id` | Réagir                      | corps `{"type": "like"}`, en-tête `X-User-Id`                      | `200 {reactions_count}` · `400` · `404`                          |
| `GET /health`     | Santé (pour Docker / Nginx) | —                                                                  | `200`                                                            |

Types de réaction : `like`, `love`, `haha`, `wow`, `sad`, `angry`.

```bash
curl -s "localhost:8080/feed?limit=3"
curl -s localhost:8080/posts/42
curl -s -X POST localhost:8080/posts    -H 'X-User-Id: 1' -H 'Content-Type: application/json' -d '{"content":"Bonjour"}'
curl -s -X POST localhost:8080/posts/42 -H 'X-User-Id: 1' -H 'Content-Type: application/json' -d '{"type":"love"}'
```

### Choix d'implémentation

- **Fil** : `WHERE id < $cursor ORDER BY id DESC LIMIT limit+1`, ce qui utilise l'index `posts(id DESC)` (≈ 1 ms sur 100 000 posts). La ligne en plus indique s'il existe une page suivante (`next_cursor = null` sinon).
- **Réaction** : transaction `BEGIN ; INSERT … ON CONFLICT (post_id, user_id) DO UPDATE SET type ; UPDATE posts SET reactions_count = reactions_count + 1 ; COMMIT`. Le compteur n'est incrémenté que pour une nouvelle réaction (test `xmax = 0`). Si l'utilisateur réagit à nouveau, seul le type change. Le verrou de ligne posé par l'`UPDATE` sérialise les réactions sur un même post : c'est le point de contention à observer sous charge (`log_lock_waits=on`).
- **Compteur dénormalisé** `posts.reactions_count` : pas de `COUNT(*)` dans le fil.
- **Sans état** : chaque réponse porte l'en-tête `X-Instance-Id` (Node) et `X-Upstream` (Nginx), ce qui permet de vérifier la répartition quand on ajoute des instances.
- Requêtes préparées nommées, `statement_timeout` de 10 s (renvoie `503`), `keepAliveTimeout` de Node (65 s) supérieur à celui de Nginx (60 s), pour éviter les 502.

## Configuration de référence 

| Élément                                                 | Valeur                        | Où                   |
| ------------------------------------------------------- | ----------------------------- | -------------------- |
| Nginx worker_processes / worker_connections / keepalive | auto / 1024 / 32              | `nginx/nginx.conf`   |
| Nginx proxy_read_timeout                                | 30 s                          | `nginx/nginx.conf`   |
| Pool pg max                                             | 20 (`PG_POOL_MAX`)            | `docker-compose.yml` |
| PostgreSQL max_connections / shared_buffers             | 100 / 256 MB                  | `docker-compose.yml` |
| CPU                                                     | Nginx 1, Node 1, PostgreSQL 2 | `docker-compose.yml` |

Format du journal Nginx : `rt=$request_time urt=$upstream_response_time uct=$upstream_connect_time upstream=$upstream_addr`.

```bash
docker compose logs -f nginx      # temps de réponse par requête
docker compose exec postgres psql -U social -c "select count(*), state from pg_stat_activity group by state;"
```

Parcours du VU (§6.2) : fil (lecture 2–6 s) → ouvre un post → réagit → pause → publie → retour au fil, avec le raccourci réaction → fil. Les probabilités de branchement produisent le mix du §6.1 :

| Action          | Étiquette k6 (`name`) | Cible |
| --------------- | --------------------- | ----- |
| GET /feed       | `feed`                | 55 %  |
| GET /posts/:id  | `post_get`            | 25 %  |
| POST /posts/:id | `react`               | 15 %  |
| POST /posts     | `post_create`         | 5 %   |

Les compteurs `action_*` du résumé k6 permettent de vérifier le mix obtenu. Seuils par défaut : erreurs < 1 %, p95 < 500 ms (fil, réaction, création) et < 200 ms (lecture d'un post).

## Passer à plusieurs instances (load balancing)

```bash
docker compose up -d --scale api=3
docker compose restart nginx   # Nginx résout les 3 IP du service "api" au démarrage
```

Attention au total des connexions : 3 instances × 20 = 60 connexions pg, sous la limite de 100.

## Tests

```bash
cd app && npm install
PGHOST=localhost PGUSER=social PGPASSWORD=social PGDATABASE=social npm test
```

Ils nécessitent une base chargée avec `db/init` (par exemple celle du `docker compose`, port 5432 publié).












## UPDATES

#### 1. try monolith service:

From the project root, docker compose up the monolith compose file:
```bash
docker compose -f monolithe/docker-compose.yml up -d --build
```
- k6:
to install k6

(if you have docker, im assuming you have linux, so i will skip explanations on how k6 could be installed on windows)


For APT:
```bash
sudo gpg -k
curl -fsSL https://dl.k6.io/key.gpg | sudo gpg --dearmor -o /usr/share/keyrings/k6-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/k6-archive-keyring.gpg] https://dl.k6.io/deb stable main" | sudo tee /etc/apt/sources.list.d/k6.list
sudo apt-get update
sudo apt-get install k6
```


For DNF:
```bash
sudo dnf install -y https://dl.k6.io/rpm/repo.rpm
sudo dnf install -y k6
```
Execute
```bash
cd k6
npm install
k6 run main.ts
```

#### 2.the WACR-RR algorithm
from project root
```bash
docker compose -f algorithms/throttle-aware/docker-compose.yml up -d --build
```

then run the k6
```bash
cd k6
k6 run main.ts
```

#### 3. HA
from project root, run these two commands to test

Build and start compose:
```bash
docker compose --project-directory ha -f monolithe/docker-compose.yml -f ha/docker-compose.ha.yml up -d --build
```

Test:
```bash
docker compose --project-directory ha -f monolithe/docker-compose.yml -f ha/docker-compose.ha.yml exec client curl -si http://172.30.0.100/health
```

#### 4.MULTI INSTANCE
```bash
cd multi-instance
cp .env.example .env
bash scripts/setup.sh
```
Then exactly as it says, in one terminal[TERMINAL A], run first:

```bash
bash scripts/live-dist.sh 
```
In another [TERMINAL B], pick the algorithm you want:
```text
least_conn
round_robin
ip_hash
random_least_conn
least_conn_weighted
hybrid
```
```bash
bash scripts/demo.sh <algorithm>
```
Then the k6 begins and you may start to observe [TERMINAL A]


