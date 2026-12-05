# Projet 9 - Étape 2 : multi-instance + load balancing

> Pour lancer les tests et faire la vidéo : voir **GUIDE-VIDEO.md**.
> Texte de la voix off de la vidéo : **COMMENTAIRE-VIDEO.md**.

## Démarrage rapide

Démonstration complète, automatique (préparation + 6 algos + résultats) :

```bash
bash scripts/video.sh
```

Ou étape par étape :

```bash
bash scripts/setup.sh                 # une fois : base neuve, démarrage, vérifications
bash scripts/demo.sh least_conn       # tester un algo (montée de 50 à 1500 req/s en 90 s)
python3 scripts/compare.py            # tableau comparatif des algos testés
python3 scripts/plot.py               # courbes -> results/resultats.html
```

Aucun `.env` n'est nécessaire : les identifiants de la base ont des valeurs par défaut dans `docker-compose.yml`.

## Arborescence

```
docker-compose.yml            # db + backend1/2/3 + nginx (variables incluses)
docker-compose.override.yml   # limites CPU/RAM (backends 0.25 CPU, backend3 0.125)
db/init/                      # schéma + seed (10 000 users, 100 000 posts)
nginx/
  00-common.conf              # resolver Docker + format de log (instance, temps)
  snippets/server.conf        # listen, logs, /nginx_status
  snippets/proxy.conf         # en-têtes proxy, keepalive, en-tête X-Upstream
  algos/
    round_robin.conf          # défaut : chacun son tour
    least_conn.conf           # moins de connexions en cours
    ip_hash.conf              # même IP -> même serveur
    random_least_conn.conf    # combinaison : random two least_conn
    least_conn_weighted.conf  # combinaison : least_conn + poids 2/2/1
    hybrid.conf               # combinaison : /feed -> random two least_conn, POST -> hash X-User-Id, reste -> round robin
k6/test.js                    # montée en charge, mix 55/25/15/5 sur les données du seed
scripts/
  video.sh                    # démonstration complète automatique (pour la vidéo)
  live_page.py                # page live results/live.html (lancée par video.sh)
  setup.sh                    # prépare tout et vérifie (à lancer en premier)
  demo.sh <algo>              # bascule nginx sur l'algo, lance la montée en charge, affiche la répartition
  demo-affinity.sh            # montre l'affinité de l'algo hybrid
  live-dist.sh                # répartition en direct par instance
  run-all.sh                  # les 6 algos à la suite
  distribution.sh             # répartition lue dans les logs nginx
  compare.py                  # tableau comparatif -> results/comparaison.md
  plot.py                     # courbes (latence pendant la montée, part de backend3) -> results/resultats.html
results/                      # créé par les tests (ignoré par git) ; anciens résultats -> results-avant-<date>/
```

## Options

```bash
bash scripts/demo.sh <algo> [req/s max] [durée]   # ex. bash scripts/demo.sh hybrid 2000 120s
MAX=1500 DURATION=90s bash scripts/run-all.sh
MODE=constant RATE=200 DURATION=60s k6 run k6/test.js   # charge fixe au lieu d'une montée
ALGOS="round_robin least_conn" bash scripts/run-all.sh
```

Tableau de bord k6 officiel pendant un test : `K6_LIVE=1 bash scripts/demo.sh <algo>`, puis http://localhost:5665
(k6 attend alors que l'onglet soit fermé pour se terminer). Par défaut, il n'ouvre pas de serveur et ne bloque pas.

## Vérifications manuelles

```bash
docker compose logs -f nginx                                    # une ligne par requête : upstream=, rt=, urt=
bash scripts/distribution.sh 30s                                # % par instance sur 30 s
curl -s -o /dev/null -D - localhost:8080/health | grep -i x-upstream   # instance qui a répondu
curl localhost:8080/nginx_status                                # connexions actives
```

## Notes

- Le test utilise les données du seed : `X-User-Id` de 1 à 10 000, posts de 1 à 100 000.
- `ip_hash` : k6 n'a qu'une IP, donc tout le trafic va sur une instance. C'est attendu.
- `setup.sh` efface la base à chaque lancement (`docker compose down -v`) pour repartir du seed.
