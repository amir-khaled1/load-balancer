# Guide : tester les 6 algos et faire la vidéo

Objectif : lancer le même test k6 sur chacun des 6 algos de répartition nginx,
et filmer en direct la différence entre eux.

---

## 0. Ce qu'il faut avoir

- Docker (avec `docker compose`)
- k6 (version 0.49 ou plus récente) : `k6 version`
- python3 et curl
- OBS Studio (gratuit) pour enregistrer l'écran

Tout se lance depuis le dossier du projet (là où il y a `docker-compose.yml`).
La première fois, rendre les scripts exécutables :

```bash
chmod +x scripts/*.sh
```

---

## 1. Ce qu'on teste (à savoir pour commenter)

- 3 instances du backend (backend1, backend2, backend3) derrière nginx.
- **backend3 a 2 fois moins de CPU** que les autres : c'est voulu, c'est ce qui fait apparaître les différences entre algos.
- 6 algos, un fichier chacun dans `nginx/algos/` :

| Algo | En une phrase |
|---|---|
| `round_robin` | Chacun son tour, sans regarder la charge |
| `least_conn` | Va au serveur qui a le moins de connexions en cours |
| `ip_hash` | Même IP client → toujours le même serveur |
| `random_least_conn` | Tire 2 serveurs au hasard, garde le moins chargé |
| `least_conn_weighted` | least_conn + poids 2/2/1 (backend3 plus faible) |
| `hybrid` | Un algo par type de route (`/feed`, écritures, lectures) |

Le test k6 (`k6/test.js`) envoie un mélange de requêtes :
30 % `GET /feed`, 40 % `GET /posts/:id`, 20 % like, 10 % création de post.

---

## 2. Démarrer et vérifier (une fois)

```bash
docker compose up -d
curl localhost:8080/health          # doit répondre 200
```

Faire un essai court pour vérifier que l'API accepte les requêtes :

```bash
ALGOS=round_robin RATE=20 DURATION=20s PAUSE=0 scripts/run-all.sh
```

À la fin, k6 affiche un résumé. Vérifier que `http_req_failed` est proche de **0 %**.

En cas d'erreur au démarrage de k6 :
- `setup : aucun post créé` → l'API refuse `POST /posts`. Vérifier que les utilisateurs 1 à 20 existent (sinon changer `USERS=...`), ou que la réponse contient bien un champ `id`.
- Beaucoup d'erreurs 400 → même cause : `X-User-Id` invalide.

---

## 3. Trouver la bonne charge (une fois)

La charge doit être assez forte pour que les algos se distinguent, sans tout faire planter.
Lancer round_robin avec plusieurs valeurs :

```bash
ALGOS=round_robin RATE=20 DURATION=30s PAUSE=0 scripts/run-all.sh
ALGOS=round_robin RATE=40 DURATION=30s PAUSE=0 scripts/run-all.sh
ALGOS=round_robin RATE=80 DURATION=30s PAUSE=0 scripts/run-all.sh
```

Garder le `RATE` où la latence **p95 commence à monter nettement**, sans erreurs massives.
**Utiliser ensuite ce même RATE pour les 6 algos** (sinon la comparaison ne vaut rien).
Dans la suite, on suppose `RATE=40`.

---

## 4. Préparer l'écran pour la vidéo

```
┌──────────────────────────┬──────────────────────┐
│                          │  Terminal 2          │
│  Navigateur              │  scripts/live-dist.sh│
│  http://localhost:5665   │  (barres par backend)│
│  (tableau de bord k6)    ├──────────────────────┤
│                          │  Terminal 3          │
│                          │  docker stats        │
├──────────────────────────┴──────────────────────┤
│  Terminal 1 : on lance les tests ici             │
└──────────────────────────────────────────────────┘
```

- **Terminal 2** : `scripts/live-dist.sh` → % de requêtes reçues par chaque backend, en direct.
- **Terminal 3** : `docker stats` → CPU de chaque conteneur (on voit backend3 saturer).
- **Navigateur** : `http://localhost:5665` → débit, latence, erreurs en direct.
  Cette page n'existe **que pendant qu'un test tourne** : l'actualiser après chaque lancement.

Conseils :
- Agrandir la police des terminaux (illisible en vidéo sinon).
- Faire une répétition complète **sans enregistrer** avant.

---

## 5. Déroulé de la vidéo (8 à 10 min)

### Intro (30 s)
Montrer l'architecture : nginx devant 3 backends, backend3 deux fois plus lent.
Dire qu'on envoie exactement la même charge à chaque algo.

### Un algo à la fois (≈ 1 min 30 chacun)

Dans le terminal 1, lancer l'algo, puis actualiser le navigateur et commenter :

```bash
ALGOS=round_robin RATE=40 DURATION=60s PAUSE=0 scripts/run-all.sh
```

Puis la même commande en changeant seulement `ALGOS=` :
`least_conn`, `ip_hash`, `random_least_conn`, `least_conn_weighted`, `hybrid`.

Quoi montrer et dire :

1. **round_robin** — barres à 33 / 33 / 33, mais backend3 est à fond dans `docker stats` et la latence monte.
   → « Il donne autant au serveur lent qu'aux autres. »
2. **least_conn** — la barre de backend3 baisse toute seule, latence meilleure.
   → « Il regarde la charge réelle des serveurs. »
3. **ip_hash** — une seule barre à 100 %.
   → « k6 envoie tout depuis une seule IP, donc tout va sur une instance : c'est la limite de l'affinité par IP. »
4. **random_least_conn** — proche de least_conn.
   → « Même efficacité, plus robuste quand il y a plusieurs répartiteurs. »
5. **least_conn_weighted** — environ 40 / 40 / 20.
   → « Les poids donnent la capacité de chaque serveur, least_conn corrige en plus en temps réel. »
6. **hybrid** — expliquer : `/feed` (lourd) → selon la charge, écritures → même instance par utilisateur, lectures → chacun son tour.
   Montrer l'affinité avec cette commande (6 fois la même instance) :
   ```bash
   for i in $(seq 6); do curl -s -o /dev/null -D - -X POST -H 'Content-Type: application/json' -H 'X-User-Id: 1' -d '{"content":"demo"}' localhost:8080/posts | grep -i x-upstream; done
   ```

### Conclusion (1 min)

```bash
python3 scripts/compare.py
```

Le tableau des 6 algos s'affiche (req/s, latence p95/p99, erreurs, % par backend).
Conclure sur l'algo qui a la meilleure latence p95 avec une répartition cohérente.

---

## 6. Ce qu'on récupère pour le rapport

Tout est dans `results/` :

- `comparaison.md` / `comparaison.csv` : tableau final des 6 algos
- `<algo>.html` : rapport k6 avec graphiques (ouvrir dans le navigateur, faire des captures)
- `<algo>-distribution.txt` : % de requêtes reçues par chaque backend

Pour lancer les 6 d'un coup, sans vidéo (≈ 8 min) :

```bash
RATE=40 DURATION=60s scripts/run-all.sh
```

---

## 7. Commandes utiles

| Besoin | Commande |
|---|---|
| Voir les logs nginx en direct | `docker compose logs -f nginx` |
| Répartition depuis le démarrage | `scripts/distribution.sh` |
| Répartition des 30 dernières secondes | `scripts/distribution.sh 30s` |
| Quelle instance répond | `curl -s -o /dev/null -D - localhost:8080/health \| grep -i x-upstream` |
| Connexions en cours dans nginx | `curl localhost:8080/nginx_status` |
| Tout arrêter | `docker compose down` |
