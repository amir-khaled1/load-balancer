# Projet 9 - Etape 2 : multi-instance + load balancing

## Arborescence

```
docker-compose.yml            # db + 3 backends + nginx
docker-compose.override.yml   # limites CPU/RAM (chargé automatiquement)
nginx/
  00-common.conf              # resolver Docker + format de log
  snippets/server.conf        # listen, logs, /nginx_status
  snippets/proxy.conf         # en-têtes proxy + keepalive + X-Upstream
  algos/
    round_robin.conf          # défaut : chacun son tour
    least_conn.conf           # moins de connexions en cours
    ip_hash.conf              # même IP -> même serveur
    random_least_conn.conf    # combinaison : random two least_conn
    least_conn_weighted.conf  # combinaison : least_conn + poids
    hybrid.conf               # combinaison : hash collant par route + random two least_conn
```

## Lancer un algo

```bash
LB_ALGO=least_conn docker compose up -d
```

`LB_ALGO` = nom d'un fichier de `nginx/algos/` sans `.conf`. Sans `LB_ALGO` : `round_robin`.
Nom mal écrit = Docker crée un dossier vide à la place du fichier et nginx ne démarre pas.

Changer d'algo sans tout relancer :

```bash
LB_ALGO=ip_hash docker compose up -d nginx
```

## Vérifier

```bash
# quelle instance répond (en-tête X-Upstream)
for i in $(seq 9); do curl -s -o /dev/null -D - localhost:8080/ | grep -i x-upstream; done

# connexions actives de nginx
curl localhost:8080/nginx_status

# temps par requête et instance choisie
docker compose logs -f nginx
```

## Notes pour les tests k6

- `ip_hash` : k6 n'a qu'une IP -> tout ira sur une seule instance. C'est attendu.
- `hybrid` : envoyer un en-tête par utilisateur virtuel, sinon la partie "collante" utilise l'IP :
  `headers: { 'X-User-Id': `${__VU}` }`
- Remplacer `/api/auth/` et `/api/cart/` dans `hybrid.conf` par les vraies routes de l'app.
- backend3 a 0.25 CPU (les autres 0.5) : c'est voulu pour que les algos se distinguent.
